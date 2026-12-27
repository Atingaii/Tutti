package cn.sparkon.tutti.ui.settings

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.YouSubPage
import cn.sparkon.tutti.system.AppUpdateState
import cn.sparkon.tutti.system.CrashReports
import cn.sparkon.tutti.system.MAX_REPORT_SCREENSHOTS
import cn.sparkon.tutti.system.ReportScreenshotAttachment
import cn.sparkon.tutti.system.ReportScreenshotError
import cn.sparkon.tutti.system.ReportScreenshotException
import cn.sparkon.tutti.system.formatReportScreenshotBatchNotice
import cn.sparkon.tutti.system.loadAndCompressReportScreenshot
import cn.sparkon.tutti.system.planReportScreenshotSelection
import cn.sparkon.tutti.system.removeReportScreenshot
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.rememberThemeStore
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import cn.sparkon.tutti.ui.hosts.HostReportDraftOutcome
import cn.sparkon.tutti.ui.hosts.hostReportDraftLanguage
import cn.sparkon.tutti.ui.hosts.requestHostReportDraft
import cn.sparkon.tutti.ui.requests.formatProblemReportFailure
import sh.kettu.kit.account.AccountNetworkException
import sh.kettu.kit.account.AccountNotSignedInException
import sh.kettu.kit.account.AccountServiceException
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.client.buildReport
import sh.kettu.kit.client.draftReport
import sh.kettu.kit.client.submitReport
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ReportNotBuiltException
import sh.kettu.kit.model.ReportNotSubmittedException
import sh.kettu.kit.model.ReportOrigin
import sh.kettu.kit.model.ReportRange
import java.io.File
import java.util.Locale

// ============================================================================
// 子页 8：Help（常见问题折叠手风琴 + 官方文档外链 + 快捷问题上报）
// ============================================================================

private data class FaqEntry(
    val id: String,
    val icon: KettuIcon,
    val question: String,
    val answer: String,
)

@Composable
internal fun HelpSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    var expandedFaqId by remember { mutableStateOf<String?>("pairing") }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    val faqs = remember(langVersion) {
        if (KettuStrings.isChinese()) {
            listOf(
                FaqEntry(
                    id = "pairing",
                    icon = KettuIcon.Scan,
                    question = "如何配对并连接到我的电脑？",
                    answer = "方式一：在电脑端和手机端登录同一个 Tutti 账号，进入「添加电脑」即可直接发起 6 位验证码核对配对。\n方式二：在电脑 Tutti 的「设置 › 远程访问」打开添加设备（服务器可运行 kettu pair），用手机扫码或粘贴配对链接即可完成本地或自建中继配对。",
                ),
                FaqEntry(
                    id = "e2ee",
                    icon = KettuIcon.ShieldCheck,
                    question = "我的代码、对话与密钥安全吗？",
                    answer = "手机与每台电脑之间采用 Noise_IKpsk1 协议建立端到端加密通道，设备私钥保存在 AndroidKeyStore 硬件隔离区且禁用云备份。Tutti 中继服务器仅透传加密后的二进制帧，无法读取你的会话、代码、文件或智能体登录态。",
                ),
                FaqEntry(
                    id = "relay",
                    icon = KettuIcon.Relay,
                    question = "Tutti 中继与自建中继有什么区别？",
                    answer = "同一 Wi-Fi 或 VPN 下，Tutti 会优先直连你的电脑；离开本地网络后会自动无缝切到测速最快的 Tutti 区域中继。如果你希望完全脱离官方服务器，也可在电脑端部署开源的 kettu-relay 并开启本地模式，全程免账号运行。",
                ),
                FaqEntry(
                    id = "notify_widget",
                    icon = KettuIcon.Bell,
                    question = "通知、Live Updates 与桌面小组件如何使用？",
                    answer = "开启通知后，当智能体等待权限批准、提问或一轮结束时，手机会第一时间收到加密推送；可直接在通知栏点「允许一次」或「拒绝」（若开启生物识别确认，允许需先解锁验证）。长按 Android 桌面还可添加「套餐限额」与「会话待办」Glance 小组件。",
                ),
                FaqEntry(
                    id = "troubleshoot",
                    icon = KettuIcon.Wrench,
                    question = "连不上电脑或遇到异常怎么办？",
                    answer = "1. 检查电脑上 Tutti 是否仍在运行且已开启远程访问；\n2. 在「你 › 连接」点击刷新测速，确认未误开「本地优先模式」；\n3. 如果问题持续，点击下方「报告问题」即可附带脱敏日志或崩溃堆栈一键发送诊断包。",
                ),
            )
        } else {
            listOf(
                FaqEntry(
                    id = "pairing",
                    icon = KettuIcon.Scan,
                    question = "How do I pair and connect to my computer?",
                    answer = "Option 1: Sign in to the same Tutti account on both devices and open Add a computer to pair with a 6-digit verification code.\nOption 2: On your computer open Settings › Remote access › Add device (or run kettu pair on a server) and scan the QR code or paste the pairing link.",
                ),
                FaqEntry(
                    id = "e2ee",
                    icon = KettuIcon.ShieldCheck,
                    question = "Are my code, prompts, and keys end-to-end encrypted?",
                    answer = "Yes. Every connection uses a Noise_IKpsk1 end-to-end encrypted channel with hardware-backed keys in AndroidKeyStore (backup disabled). The Tutti relay forwards only opaque ciphertext and never sees sessions, prompts, code, files, or agent credentials.",
                ),
                FaqEntry(
                    id = "relay",
                    icon = KettuIcon.Relay,
                    question = "How do the Tutti relay and self-hosted relay work?",
                    answer = "Tutti prefers direct LAN/VPN links when available and switches seamlessly to the fastest Tutti relay region when away. For fully independent hosting, run the open-source kettu-relay on your own server—no Tutti account required.",
                ),
                FaqEntry(
                    id = "notify_widget",
                    icon = KettuIcon.Bell,
                    question = "How do notifications, Live Updates, and widgets work?",
                    answer = "When an agent needs approval or finishes a turn, Tutti sends an encrypted alert with quick Allow once / Deny actions (biometric lock restricts Allow until unlocked). You can also pin Glance home-screen widgets for plan limits and waiting sessions.",
                ),
                FaqEntry(
                    id = "troubleshoot",
                    icon = KettuIcon.Wrench,
                    question = "What if a computer won't connect or something breaks?",
                    answer = "1. Confirm Tutti is running on the computer with Remote access turned on.\n2. Open You › Connection to refresh relay ping and check that Local-only mode isn't blocking remote reach.\n3. Tap Report a problem below to submit sanitized diagnostic logs or crash reports.",
                ),
            )
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(title = KettuStrings.t("Help"), onBack = onBack)

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // 1. 常见问题折叠手风琴卡片
            item(key = "help_faq") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "常见问题" else "Frequently asked questions",
                ) {
                    faqs.forEachIndexed { idx, faq ->
                        if (idx > 0) SettingsRowDivider()
                        val expanded = expandedFaqId == faq.id
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { expandedFaqId = if (expanded) null else faq.id }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                    KettuIconView(
                                        icon = faq.icon,
                                        size = 19.dp,
                                        tint = if (expanded) colors.control else colors.iconInk,
                                    )
                                }
                                Text(
                                    text = faq.question,
                                    style = KettuType.rowTitle.copy(
                                        fontWeight = if (expanded) FontWeight.SemiBold else FontWeight.Medium,
                                    ),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuIconView(
                                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                                    size = 16.dp,
                                    tint = colors.faint,
                                )
                            }
                            AnimatedVisibility(
                                visible = expanded,
                                enter = fadeIn() + expandVertically(),
                                exit = fadeOut() + shrinkVertically(),
                            ) {
                                Text(
                                    text = faq.answer,
                                    style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 20.sp),
                                    color = colors.ink2,
                                    modifier = Modifier.padding(start = 36.dp, top = 8.dp, end = 4.dp),
                                )
                            }
                        }
                    }
                }
            }

            // 2. 官方帮助文档与版本说明
            item(key = "help_docs") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "文档与指南" else "Documentation",
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Docs"),
                        icon = KettuIcon.Book,
                        value = "tutti.sparkon.cn",
                        showExternal = true,
                        onClick = { pendingExternalUrl = app.account.page("/docs/") },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("What's new"),
                        icon = KettuIcon.Sparkles,
                        value = "v${BuildConfig.VERSION_NAME}",
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.WhatsNew)) },
                    )
                }
            }

            // 3. 快捷反馈与社区支持
            item(key = "help_support") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "反馈与社区" else "Support & community",
                    footer = if (KettuStrings.isChinese()) {
                        "提交问题前可预览所有附带的诊断内容，不会包含任何对话明文或密钥。"
                    } else {
                        "You review everything attached before sending. Logs hold no prompts, code, or keys."
                    },
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Report a problem"),
                        subtitle = if (KettuStrings.isChinese()) "提交本机日志、崩溃堆栈或电脑诊断包" else "Send device logs, crash reports, or computer diagnostics",
                        icon = KettuIcon.Bug,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.PhoneReport(includeCrash = false)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Star Kettu on GitHub"),
                        icon = KettuIcon.Github,
                        value = "Atingaii/Tutti",
                        showExternal = true,
                        onClick = { pendingExternalUrl = KETTU_GITHUB_URL },
                    )
                }
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// 子页 9：WhatsNew（当前版本原生 Android 端核心更新亮点清单）
// ============================================================================

private data class WhatsNewHighlight(
    val icon: KettuIcon,
    val title: String,
    val detail: String,
)

@Composable
internal fun WhatsNewSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    val highlights = remember(langVersion) {
        if (KettuStrings.isChinese()) {
            listOf(
                WhatsNewHighlight(
                    icon = KettuIcon.ShieldCheck,
                    title = "端到端 Noise 加密通道",
                    detail = "基于 Noise_IKpsk1 协议与 AndroidKeyStore 硬件密钥库，自动在局域网直连、多区域 Tutti 中继与自建中继间无感切换。",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Sliders,
                    title = "桌面同款 Model Picker 与上下文环",
                    detail = "随时切换各电脑上的智能体、模型、推理强度与权限模式，实时查看上下文占用饼图与分项拆解。",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.CheckCircle,
                    title = "15 种交互式请求卡片",
                    detail = "覆盖命令审批、文件改动 Diff、提问表单、计划审阅、Workflow 建议与终端/标签页授权，首页与会话底部均可直接回答。",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Artifacts,
                    title = "产物 · 定时任务 · 用量 · 电脑 · 应用市场",
                    detail = "全套移动端原生管理：离线渲染 Mermaid/KaTeX/SVG、定时任务调度、套餐限额与热力图用量分析、多机管理与社区市场。",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Fingerprint,
                    title = "Glance 桌面小组件、Live Updates 与生物识别锁",
                    detail = "支持主屏幕套餐限额与会话待办小组件、状态栏常驻待办进度、应用生物识别锁、后台隐私模糊与终端 5 分钟独立解锁。",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Appearance,
                    title = "7 档实时字号、6 款品牌图标与即时语言切换",
                    detail = "浅色/深色/跟随系统三态切换、7 档字号实时缩放、6 款桌面图标以及无需重启的简体中文 / English 无缝切换。",
                ),
            )
        } else {
            listOf(
                WhatsNewHighlight(
                    icon = KettuIcon.ShieldCheck,
                    title = "End-to-end Noise encryption",
                    detail = "Noise_IKpsk1 transport backed by AndroidKeyStore keys, switching smoothly across direct LAN, multi-region Tutti relays, and self-hosted relays.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Sliders,
                    title = "Desktop-grade Model Picker & context breakdown",
                    detail = "Switch agents, models, reasoning effort, and permission modes on the fly with live context pie charts.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.CheckCircle,
                    title = "15 interactive request cards",
                    detail = "Approve commands, inspect file diffs, answer questions, review plans, and respond to workflow prompts right from Home or the session dock.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Artifacts,
                    title = "Artifacts, Routines, Usage, Hosts & Marketplace",
                    detail = "Full native management with offline Mermaid/KaTeX/SVG rendering, scheduled routines, plan-limit rings, activity heatmaps, and community plugins.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Fingerprint,
                    title = "Glance widgets, Live Updates & biometric lock",
                    detail = "Home-screen widgets for plan limits and active sessions, ongoing waiting notifications, biometric app lock, background blur, and 5-minute terminal lock.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Appearance,
                    title = "Dynamic themes, 7-step text size, 15 app icons & instant language switch",
                    detail = "Sync custom light/dark themes from your computer, pick Classic or Origami launcher icons, scale text across 7 steps, and switch languages without restarting.",
                ),
                WhatsNewHighlight(
                    icon = KettuIcon.Server,
                    title = "Model Providers, SSH Servers & owner-editable Remote Access",
                    detail = "Manage custom AI model providers, inspect and trust SSH host-key fingerprints, approve encrypted Cloud Sync items, and configure remote access directly from your phone.",
                ),
            )
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(title = KettuStrings.t("What's new"), onBack = onBack)

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            item(key = "whatsnew_current") {
                SettingsGroupSection(
                    header = "v${BuildConfig.VERSION_NAME}",
                    headerTrailing = {
                        KettuTag(
                            text = if (KettuStrings.isChinese()) "当前版本" else "This version",
                            color = colors.primaryInk,
                            background = colors.primaryBg,
                        )
                    },
                    contentPadding = PaddingValues(14.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        highlights.forEachIndexed { idx, item ->
                            if (idx > 0) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.Top,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(34.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.subtle),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = item.icon, size = 18.dp, tint = colors.control)
                                }
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Text(
                                        text = item.title,
                                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = item.detail,
                                        style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                                        color = colors.ink2,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            item(key = "whatsnew_all_releases") {
                SettingsGroupSection {
                    SettingsItemRow(
                        title = KettuStrings.t("Every release"),
                        icon = KettuIcon.List,
                        value = "tutti.sparkon.cn",
                        showExternal = true,
                        onClick = { pendingExternalUrl = app.account.page("/changelog/") },
                    )
                }
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// Sub-screen 10: About (official Kettu brand icon, version & build info, links, diagnostics copy)
// ============================================================================

@Composable
internal fun AboutSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val updateState by app.updater.state.collectAsState()
    val availableUpdate by app.updater.availableRelease.collectAsState()
    val themeState by rememberThemeStore().state.collectAsState()
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    val zh = KettuStrings.isChinese()

    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    val hostVersions = remember(ui.hosts) {
        ui.hosts.mapNotNull { it.state.value.version?.takeIf { v -> v.isNotBlank() } }.distinct()
    }

    fun buildDiagnosticsSummary(): String = buildString {
        appendLine("Tutti for Android v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
        appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL}")
        appendLine("OS: Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
        appendLine("ABI: ${Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"}")
        appendLine("Language: ${ui.language} | Appearance: ${ui.appearance.key} | Theme: ${themeState.activeThemeName}")
        appendLine("Local mode: ${ui.localMode} | Relay enabled: ${ui.relayEnabled}")
        appendLine("Signed in: ${accountStatus is AccountStatus.SignedIn}")
        appendLine("Paired computers: ${ui.hosts.size}" + if (hostVersions.isNotEmpty()) " (host versions: ${hostVersions.joinToString(", ")})" else "")
    }.trim()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(title = KettuStrings.t("About"), onBack = onBack)

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // 1. Official Kettu brand icon hero and version / build info
            item(key = "about_hero") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    KettuBrandIcon(
                        size = 88.dp,
                        appIcon = ui.appIcon,
                        elevated = true,
                    )
                    Spacer(Modifier.height(14.dp))
                    Text(
                        text = if (KettuStrings.isChinese()) "Tutti Android 版" else "Tutti for Android",
                        style = KettuType.pageTitle.copy(fontSize = 21.sp),
                        color = colors.ink,
                    )
                    Spacer(Modifier.height(3.dp))
                    Text(
                        text = "v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                        style = KettuType.mono.copy(fontSize = 14.sp),
                        color = colors.ink3,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = "Android ${Build.VERSION.RELEASE} · API ${Build.VERSION.SDK_INT}",
                        style = KettuType.facts,
                        color = colors.faint,
                    )
                }
            }

            // 1.5 在线软件更新检查与安装入口
            item(key = "about_update") {
                val (statusTitle, statusSubtitle) = when (val s = updateState) {
                    is AppUpdateState.Checking ->
                        (if (zh) "正在检查更新…" else "Checking for updates…") to null
                    is AppUpdateState.Downloading -> {
                        val pct = (s.progress * 100f).toInt().coerceIn(0, 100)
                        (if (zh) "正在下载 v${s.release.version} ($pct%)" else "Downloading v${s.release.version} ($pct%)") to
                            (if (zh) "点击查看下载进度" else "Tap to view progress")
                    }
                    is AppUpdateState.Verifying ->
                        (if (zh) "正在校验 v${s.release.version}…" else "Verifying v${s.release.version}…") to null
                    is AppUpdateState.NeedsInstallPermission ->
                        (if (zh) "需要开启安装权限" else "Install permission needed") to
                            (if (zh) "开启权限后返回此处确认安装" else "Tap to allow installs from Tutti")
                    is AppUpdateState.ReadyToInstall ->
                        (if (zh) "v${s.release.version} 已准备就绪" else "v${s.release.version} ready to install") to
                            (if (zh) "点击立即覆盖安装" else "Tap to install now")
                    is AppUpdateState.Available ->
                        (if (zh) "发现新版本 v${s.release.version}" else "Update available: v${s.release.version}") to
                            (if (zh) "点击查看更新说明并在线升级" else "Tap to view notes and update")
                    is AppUpdateState.UpToDate ->
                        (if (zh) "已是最新版本" else "Up to date") to
                            (if (zh) "当前为最新正式版 v${BuildConfig.VERSION_NAME}，点击重新检查" else "v${BuildConfig.VERSION_NAME} is the latest release. Tap to recheck.")
                    is AppUpdateState.Failed ->
                        (if (zh) "检查更新失败" else "Update check failed") to s.message
                    AppUpdateState.Idle ->
                        if (availableUpdate != null) {
                            (if (zh) "发现新版本 v${availableUpdate!!.version}" else "Update available: v${availableUpdate!!.version}") to
                                (if (zh) "点击立即更新" else "Tap to update")
                        } else {
                            (if (zh) "检查更新" else "Check for updates") to
                                (if (zh) "从官方下载服务检查 Android 新版本" else "Check tutti.sparkon.cn for newer releases")
                        }
                }
                SettingsGroupSection(
                    header = if (zh) "软件更新" else "Software Update",
                ) {
                    SettingsItemRow(
                        title = statusTitle,
                        subtitle = statusSubtitle,
                        icon = if (availableUpdate != null) KettuIcon.Download else KettuIcon.Refresh,
                        iconTint = if (availableUpdate != null) colors.primaryInk else colors.iconInk,
                        trailing = when {
                            updateState is AppUpdateState.Checking || updateState is AppUpdateState.Verifying -> {
                                {
                                    DotMatrix(
                                        size = 14.dp,
                                        color = colors.control,
                                    )
                                }
                            }
                            availableUpdate != null -> {
                                {
                                    KettuTag(
                                        text = "v${availableUpdate!!.version}",
                                        color = colors.primaryInk,
                                        background = colors.primaryBg,
                                    )
                                }
                            }
                            else -> null
                        },
                        showChevron = updateState !is AppUpdateState.Checking && updateState !is AppUpdateState.Verifying,
                        onClick = {
                            when (updateState) {
                                is AppUpdateState.Checking, is AppUpdateState.Verifying -> Unit
                                is AppUpdateState.Downloading,
                                is AppUpdateState.NeedsInstallPermission,
                                is AppUpdateState.ReadyToInstall,
                                is AppUpdateState.Available,
                                -> app.updater.openDialog()
                                else -> {
                                    if (availableUpdate != null) {
                                        app.updater.openDialog()
                                    } else {
                                        app.updater.checkForUpdates(manual = true)
                                    }
                                }
                            }
                        },
                    )
                    if (updateState is AppUpdateState.Available) {
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = if (zh) "重新检查更新" else "Check again",
                            icon = KettuIcon.Refresh,
                            onClick = { app.updater.checkForUpdates(manual = true) },
                        )
                    }
                    SettingsRowDivider()
                    AutomaticUpdateChecksRow(app)
                }
            }

            // 2. 官网、GitHub、隐私政策与开源致谢
            item(key = "about_links") {
                SettingsGroupSection(
                    footer = if (hostVersions.isNotEmpty()) {
                        if (KettuStrings.isChinese()) {
                            "你的电脑运行着 Tutti ${hostVersions.joinToString("、")}。© 2026 Tutti"
                        } else {
                            "Your computers run Tutti ${hostVersions.joinToString(", ")}. © 2026 Tutti"
                        }
                    } else {
                        "© 2026 Tutti"
                    },
                ) {
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "官方网站" else "Website",
                        subtitle = "tutti.sparkon.cn",
                        icon = KettuIcon.Globe,
                        showExternal = true,
                        onClick = { pendingExternalUrl = KETTU_WEBSITE_URL },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = "GitHub",
                        subtitle = "Atingaii/Tutti",
                        icon = KettuIcon.Github,
                        showExternal = true,
                        onClick = { pendingExternalUrl = KETTU_GITHUB_URL },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "数据存储说明" else "Data storage",
                        icon = KettuIcon.Shield,
                        showExternal = true,
                        onClick = { pendingExternalUrl = app.account.page("/privacy/") },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Acknowledgements"),
                        icon = KettuIcon.Doc,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Acknowledgements)) },
                    )
                }
            }

            // 3. 拷贝诊断信息卡片
            item(key = "about_diagnostics") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "诊断信息" else "Diagnostics",
                    footer = if (KettuStrings.isChinese()) {
                        "仅包含应用版本、系统型号与连接模式摘要，不含任何密钥或聊天内容。"
                    } else {
                        "Includes app version, device model, and connection mode only—never keys or session contents."
                    },
                    contentPadding = PaddingValues(14.dp),
                ) {
                    Text(
                        text = buildDiagnosticsSummary(),
                        style = KettuType.code.copy(fontSize = 12.sp, lineHeight = 18.sp),
                        color = colors.ink2,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.codeBlock)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(10.dp),
                    )
                    Spacer(Modifier.height(12.dp))
                    KettuButton(
                        text = if (KettuStrings.isChinese()) "拷贝诊断信息" else "Copy diagnostic info",
                        icon = KettuIcon.Copy,
                        style = KettuButtonStyle.Primary,
                        onClick = {
                            clipboard.setText(AnnotatedString(buildDiagnosticsSummary()))
                            app.showToast(KettuStrings.t("Copied"))
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// Sub-screen 11: Acknowledgements (open-source licenses, host versions, trademarks)
// ============================================================================

@Composable
internal fun AcknowledgementsSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    val hostVersions = remember(ui.hosts) {
        ui.hosts.mapNotNull { it.state.value.version?.takeIf { v -> v.isNotBlank() } }
            .distinct()
            .sortedDescending()
    }
    val licenses = remember {
        listOf(
            Triple("Jetpack Compose & AndroidX", "Apache-2.0", "https://developer.android.com/jetpack/compose"),
            Triple("Kotlin Coroutines & Serialization", "Apache-2.0", "https://github.com/Kotlin/kotlinx.coroutines"),
            Triple("OkHttp", "Apache-2.0", "https://square.github.io/okhttp/"),
            Triple("WebRTC (stream-webrtc-android)", "Apache-2.0 / BSD-3-Clause", "https://github.com/GetStream/stream-webrtc-android"),
            Triple("Coil", "Apache-2.0", "https://github.com/coil-kt/coil"),
            Triple("ZXing", "Apache-2.0", "https://github.com/zxing/zxing"),
            Triple("KaTeX", "MIT", "https://github.com/KaTeX/KaTeX"),
            Triple("Mermaid", "MIT", "https://github.com/mermaid-js/mermaid"),
            Triple("JetBrains Mono", "OFL-1.1", "https://github.com/JetBrains/JetBrainsMono"),
            Triple("Source Serif 4", "OFL-1.1", "https://github.com/adobe-fonts/source-serif"),
            Triple("Simple Icons", "CC0-1.0", "https://simpleicons.org"),
            Triple("Hugeicons", "MIT", "https://hugeicons.com"),
        )
    }

    val footerText = buildString {
        if (hostVersions.isNotEmpty()) {
            val joined = if (KettuStrings.isChinese()) {
                hostVersions.joinToString("、")
            } else {
                hostVersions.joinToString(", ")
            }
            appendLine(KettuStrings.tf("Your computers run Kettu %@.", joined))
        }
        appendLine(KettuStrings.t("The agents' names and marks are trademarks of their owners."))
        append("© 2026 Tutti")
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(title = KettuStrings.t("Acknowledgements"), onBack = onBack)

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            item(key = "ack_licenses") {
                SettingsGroupSection(
                    header = KettuStrings.t("Licenses"),
                    footer = footerText,
                ) {
                    licenses.forEachIndexed { idx, (name, license, url) ->
                        if (idx > 0) SettingsRowDivider()
                        SettingsItemRow(
                            title = name,
                            value = license,
                            showExternal = true,
                            onClick = { pendingExternalUrl = url },
                        )
                    }
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Agent marks"),
                        value = KettuStrings.t("Their owners'"),
                    )
                }
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// 3. LanguageScreen：无重启即时语言切换页（三项大圆角单选卡片）
// ============================================================================

@Composable
fun LanguageScreen(
    app: AppModel,
    onBack: () -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recompose = langVersion
    val ui by app.state.collectAsState()
    val colors = Palette.colors

    val systemMatched = remember(langVersion) {
        if (Locale.getDefault().language.startsWith("zh")) "简体中文" else "English"
    }

    val choices = remember(langVersion, systemMatched) {
        listOf(
            Triple(
                "system",
                if (KettuStrings.isChinese()) "跟随系统" else "Follow system",
                if (KettuStrings.isChinese()) "当前系统语言：$systemMatched" else "System language: $systemMatched",
            ),
            Triple(
                "en",
                "English",
                if (KettuStrings.isChinese()) "英语" else null,
            ),
            Triple(
                "zh-CN",
                "简体中文",
                if (KettuStrings.isChinese()) null else "Chinese, Simplified",
            ),
        )
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(title = KettuStrings.t("Language"), onBack = onBack)

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(key = "lang_cards") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    choices.forEach { (code, title, subtitle) ->
                        val selected = ui.language == code
                        val shape = RoundedCornerShape(16.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(if (selected) colors.controlTint else colors.card)
                                .border(
                                    width = if (selected) 1.5.dp else 0.5.dp,
                                    color = if (selected) colors.control else colors.line,
                                    shape = shape,
                                )
                                .clickable { app.setLanguage(code) }
                                .padding(horizontal = 16.dp, vertical = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Text(
                                    text = title,
                                    style = KettuType.rowTitle.copy(
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                    ),
                                    color = colors.ink,
                                )
                                if (!subtitle.isNullOrBlank()) {
                                    Text(
                                        text = subtitle,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            if (selected) {
                                Box(
                                    modifier = Modifier
                                        .size(26.dp)
                                        .clip(CircleShape)
                                        .background(colors.control),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.onFill)
                                }
                            } else {
                                Box(
                                    modifier = Modifier
                                        .size(22.dp)
                                        .clip(CircleShape)
                                        .border(1.5.dp, colors.lineStrong, CircleShape),
                                )
                            }
                        }
                    }
                }
            }

            item(key = "lang_note") {
                Text(
                    text = KettuStrings.t("Agents keep answering in the language you write to them."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
            }
        }
    }
}

// ============================================================================
// 4. PhoneReportScreen：本机问题反馈与崩溃日志上报页（1:1 复刻 iOS PhoneReportPage）
// ============================================================================

@Composable
fun PhoneReportScreen(
    app: AppModel,
    includeCrash: Boolean = false,
    onBack: () -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recompose = langVersion
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    val signedIn = accountStatus is AccountStatus.SignedIn
    val hostPairs = collectKeyedHostStates(ui.hosts)
    val onlineHosts = remember(hostPairs) {
        hostPairs.filter { it.second.linkVisual == HostLinkVisual.Online }
    }

    val diagnosticsDir = remember { File(app.context.filesDir, "diagnostics") }
    val crashFile = remember { File(diagnosticsDir, "last_crash.txt") }
    val appLogFile = remember { File(diagnosticsDir, "app.log") }

    var description by remember { mutableStateOf("") }
    var draftNote by remember { mutableStateOf<String?>(null) }
    var drafting by remember { mutableStateOf(false) }

    var screenshots by remember { mutableStateOf<List<ReportScreenshotAttachment>>(emptyList()) }
    var loadingScreenshotUris by remember { mutableStateOf<Set<String>>(emptySet()) }
    var screenshotNotice by remember { mutableStateOf<String?>(null) }
    var previewScreenshotIndex by remember { mutableStateOf<Int?>(null) }

    var withDeviceLog by remember { mutableStateOf(true) }
    var hasCrashFile by remember { mutableStateOf(app.crashReports.hasCrashReport()) }
    var crashPreview by remember { mutableStateOf<String?>(null) }
    var crashExpanded by remember { mutableStateOf(includeCrash) }
    var withCrash by remember(includeCrash) {
        mutableStateOf(includeCrash || app.crashReports.hasCrashReport())
    }

    var attachHostLogs by remember { mutableStateOf(false) }
    var selectedHostId by remember(onlineHosts) {
        mutableStateOf(
            ui.hostFilter?.takeIf { id -> onlineHosts.any { it.first.id == id } }
                ?: onlineHosts.firstOrNull()?.first?.id,
        )
    }
    var selectedRange by remember { mutableStateOf<ReportRange>(ReportRange.TODAY) }

    var sending by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var submittedReportId by remember { mutableStateOf<String?>(null) }
    var submittedHostReportId by remember { mutableStateOf<String?>(null) }

    val screenshotPicker = rememberReportScreenshotPicker(
        onUrisPicked = { picked ->
            val uriByKey = picked.associateBy { it.toString() }
            val existingKeys = screenshots.map { it.sourceUri }.toSet() + loadingScreenshotUris
            val plan = planReportScreenshotSelection(
                pickedUris = picked.map { it.toString() },
                existingUris = existingKeys,
                occupiedCount = screenshots.size + loadingScreenshotUris.size,
            )
            if (plan.acceptedUris.isEmpty()) {
                screenshotNotice = formatReportScreenshotBatchNotice(plan, emptyList())
                return@rememberReportScreenshotPicker
            }
            screenshotNotice = null
            loadingScreenshotUris = loadingScreenshotUris + plan.acceptedUris
            scope.launch {
                val batchErrors = mutableListOf<ReportScreenshotError>()
                for (uriKey in plan.acceptedUris) {
                    val uri = uriByKey[uriKey] ?: Uri.parse(uriKey)
                    try {
                        val processed = withContext(Dispatchers.IO) {
                            loadAndCompressReportScreenshot(context, uri)
                        }
                        if (screenshots.size < MAX_REPORT_SCREENSHOTS &&
                            screenshots.none { it.sourceUri == processed.sourceUri }
                        ) {
                            screenshots = screenshots + processed
                        }
                    } catch (cancel: CancellationException) {
                        throw cancel
                    } catch (err: ReportScreenshotException) {
                        batchErrors += err.error
                    } catch (_: Throwable) {
                        batchErrors += ReportScreenshotError.UNREADABLE
                    } finally {
                        loadingScreenshotUris = loadingScreenshotUris - uriKey
                    }
                }
                screenshotNotice = formatReportScreenshotBatchNotice(plan, batchErrors)
            }
        },
        onPickerUnavailable = { message ->
            screenshotNotice = message
        },
    )

    // 进入时若由崩溃提醒打开则关闭横幅，并异步读取崩溃堆栈摘要
    LaunchedEffect(includeCrash) {
        if (includeCrash) app.crashReports.closeNotice()
        withContext(Dispatchers.IO) {
            hasCrashFile = crashFile.exists()
            crashPreview = if (crashFile.exists()) {
                runCatching { crashFile.readLines().take(18).joinToString("\n") }.getOrNull()
            } else {
                null
            }
        }
    }

    val chosenOnlineHost = remember(onlineHosts, selectedHostId) {
        onlineHosts.firstOrNull { it.first.id == selectedHostId } ?: onlineHosts.firstOrNull()
    }

    /** Builds a plain-text diagnostic summary for local sharing and clipboard export. */
    suspend fun buildExportSummary(): String = withContext(Dispatchers.IO) {
        buildString {
            appendLine("=== Tutti Android Diagnostic Report ===")
            appendLine("App: v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL} / Android ${Build.VERSION.RELEASE}")
            appendLine("Signed in: $signedIn | Local mode: ${ui.localMode} | Relay: ${ui.relayEnabled}")
            if (screenshots.isNotEmpty()) {
                appendLine("Screenshots attached: ${screenshots.size}")
            }
            appendLine()
            appendLine("--- Description ---")
            appendLine(description.trim().ifEmpty { "(no description)" })
            if (withCrash && crashFile.exists()) {
                appendLine()
                appendLine("--- Last Crash ---")
                appendLine(runCatching { crashFile.readText().take(6000) }.getOrDefault(""))
            }
            if (withDeviceLog && appLogFile.exists()) {
                appendLine()
                appendLine("--- Recent App Log ---")
                appendLine(runCatching { appLogFile.readLines().takeLast(80).joinToString("\n") }.getOrDefault(""))
            }
        }
    }

    fun requestHostDraft() {
        val target = chosenOnlineHost ?: return
        if (drafting) return
        val hostOnline = target.second.effectiveLinkVisual() == HostLinkVisual.Online && target.first.isOnline
        drafting = true
        scope.launch {
            try {
                when (
                    val outcome = requestHostReportDraft(
                        isHostOnline = hostOnline,
                        hostName = target.second.name,
                        origin = if (includeCrash || withCrash) ReportOrigin.CRASH else null,
                        language = hostReportDraftLanguage(),
                        appName = context.getString(R.string.app_name),
                    ) { origin, lang ->
                        target.first.client.draftReport(
                            origin = origin,
                            sessionId = null,
                            agentId = null,
                            error = null,
                            language = lang,
                        )
                    }
                ) {
                    is HostReportDraftOutcome.Drafted -> {
                        description = outcome.draft
                        draftNote = outcome.note
                    }
                    is HostReportDraftOutcome.Empty -> {
                        draftNote = outcome.message
                        app.showToast(outcome.message)
                    }
                    is HostReportDraftOutcome.HostOffline -> {
                        app.showToast(outcome.message)
                    }
                    is HostReportDraftOutcome.Failed -> {
                        app.showToast(outcome.message)
                    }
                }
            } finally {
                drafting = false
            }
        }
    }

    fun submitProblemReport() {
        val trimmed = description.trim()
        if (trimmed.isEmpty()) {
            errorMessage = if (KettuStrings.isChinese()) "请先简单描述遇到的问题。" else "Please describe what happened first."
            return
        }
        val useHost = attachHostLogs && chosenOnlineHost != null
        if (!signedIn && !useHost) {
            errorMessage = if (KettuStrings.isChinese()) {
                "当前未登录 Tutti 账号，请先在「你 › 账号」登录，或附带一台已登录的在线电脑，也可点击下方本地导出分享。"
            } else {
                "Sign in to Tutti under You to send a report from this device, or export and share the summary locally."
            }
            return
        }
        if (!signedIn && screenshots.isNotEmpty()) {
            errorMessage = KettuStrings.t("Sign in to Kettu under You to upload screenshots with this report.")
            return
        }
        sending = true
        errorMessage = null
        submittedHostReportId = null
        val hostVersions = hostPairs.mapNotNull { it.second.version }
        val hostTarget = if (useHost) chosenOnlineHost else null
        val attachedScreenshots = screenshots.map { it.toDiagnosticScreenshot() }
        scope.launch {
            try {
                var hostRefId: String? = null
                if (hostTarget != null) {
                    val built = hostTarget.first.client.buildReport(
                        description = trimmed,
                        range = selectedRange,
                        extras = emptyList(),
                    )
                    val submitted = hostTarget.first.client.submitReport(built.ref)
                    hostRefId = submitted.id
                    submittedHostReportId = submitted.id
                }

                if (signedIn) {
                    val bundleBytes = withContext(Dispatchers.IO) {
                        app.crashReports.packBundle(
                            includeLog = withDeviceLog,
                            includeCrash = withCrash && hasCrashFile,
                            deviceFacts = CrashReports.defaultDeviceFacts(hostVersions),
                            screenshots = attachedScreenshots,
                        )
                    }
                    val fullDesc = buildString {
                        append(trimmed)
                        if (hostRefId != null && hostTarget != null) {
                            append("\n\nLogs from ${hostTarget.second.name}: $hostRefId")
                        }
                    }
                    val phoneId = app.account.submitReport(
                        bundle = bundleBytes,
                        description = fullDesc,
                        version = app.clientInfo.version,
                        platform = app.clientInfo.platform,
                    )
                    submittedReportId = phoneId
                    if (withCrash) {
                        app.crashReports.closeNotice()
                    }
                } else if (hostRefId != null) {
                    submittedReportId = hostRefId
                }
            } catch (err: Throwable) {
                errorMessage = formatReportFailure(err, hostName = hostTarget?.second?.name)
            } finally {
                sending = false
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SettingsTopBar(
            title = KettuStrings.t("Report a problem"),
            onBack = onBack,
        )

        if (submittedReportId != null) {
            // 发送成功回执页（展示 KR-XXXXXX 编号与一键复制）
            ReportSubmittedSuccessView(
                reportId = submittedReportId!!,
                hostReportId = submittedHostReportId.takeIf { it != submittedReportId },
                onCopyId = { id ->
                    clipboard.setText(AnnotatedString(id))
                    app.showToast(KettuStrings.t("Copied"))
                },
                onDone = onBack,
            )
            return@Column
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // 1. 问题描述输入卡片
            item(key = "report_desc") {
                SettingsGroupSection(
                    header = KettuStrings.t("What happened"),
                    headerTrailing = if (chosenOnlineHost != null) {
                        {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable(enabled = !drafting) { requestHostDraft() }
                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                if (drafting) {
                                    DotMatrix(
                                        size = 13.dp,
                                        color = colors.control,
                                    )
                                } else {
                                    KettuIconView(icon = KettuIcon.Sparkles, size = 14.dp, tint = colors.control)
                                }
                                Text(
                                    text = KettuStrings.t("Draft from computer"),
                                    style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                                    color = colors.control,
                                )
                            }
                        }
                    } else {
                        null
                    },
                    footer = draftNote,
                    contentPadding = PaddingValues(14.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(12.dp),
                    ) {
                        if (description.isEmpty()) {
                            Text(
                                text = KettuStrings.t("What happened, and what you expected"),
                                style = KettuType.body,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = description,
                            onValueChange = {
                                description = it
                                errorMessage = null
                            },
                            textStyle = KettuType.body.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            minLines = 4,
                            maxLines = 10,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }

            // Optional screenshots attached via the zero-permission Android system Photo Picker
            item(key = "report_screenshots") {
                ReportScreenshotsSection(
                    screenshots = screenshots,
                    loadingCount = loadingScreenshotUris.size,
                    noticeMessage = screenshotNotice,
                    disabled = sending,
                    onAddClick = {
                        screenshotPicker.launch(screenshots.size, loadingScreenshotUris.size)
                    },
                    onPreviewClick = { index ->
                        previewScreenshotIndex = index
                    },
                    onRemoveClick = { id ->
                        screenshots = removeReportScreenshot(screenshots, id)
                        screenshotNotice = null
                        val activePreview = previewScreenshotIndex
                        if (activePreview != null && activePreview >= screenshots.size) {
                            previewScreenshotIndex = screenshots.lastIndex.takeIf { it >= 0 }
                        }
                    },
                    onDismissNotice = { screenshotNotice = null },
                )
            }

            // 2. 本机日志与崩溃报告附件卡片
            item(key = "report_local_attachments") {
                SettingsGroupSection(
                    header = KettuStrings.t("Attached"),
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "这台设备的运行日志" else "This device's log",
                        subtitle = KettuStrings.t("Connections, requests and errors"),
                        icon = KettuIcon.Phone,
                        checked = withDeviceLog,
                        onCheckedChange = { withDeviceLog = it },
                    )
                    SettingsRowDivider()
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "包含最近一次崩溃报告" else "Include latest crash report",
                        subtitle = if (hasCrashFile) {
                            if (KettuStrings.isChinese()) "已捕获上次意外退出的调用栈摘要" else "Stack trace captured from the last crash"
                        } else {
                            if (KettuStrings.isChinese()) "本机当前未检测到崩溃记录" else "No crash report recorded on this device"
                        },
                        icon = KettuIcon.Alert,
                        iconTint = if (hasCrashFile) colors.fox else colors.iconInk,
                        checked = withCrash,
                        onCheckedChange = { withCrash = it },
                    )

                    if (hasCrashFile && !crashPreview.isNullOrBlank()) {
                        SettingsRowDivider(startIndent = 14.dp)
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { crashExpanded = !crashExpanded },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = if (KettuStrings.isChinese()) "崩溃堆栈摘要" else "Crash stack preview",
                                    style = KettuType.buttonSmall,
                                    color = colors.ink2,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = if (KettuStrings.isChinese()) "清除记录" else "Clear crash",
                                    style = KettuType.buttonSmall.copy(fontSize = 12.5.sp),
                                    color = colors.danger,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable {
                                            scope.launch {
                                                withContext(Dispatchers.IO) { runCatching { crashFile.delete() } }
                                                app.crashReports.closeNotice()
                                                hasCrashFile = false
                                                crashPreview = null
                                                withCrash = false
                                                app.showToast(KettuStrings.t("Cleared"))
                                            }
                                        }
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                )
                                KettuIconView(
                                    icon = if (crashExpanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                                    size = 15.dp,
                                    tint = colors.faint,
                                )
                            }
                            AnimatedVisibility(visible = crashExpanded) {
                                SelectionContainer {
                                    Text(
                                        text = crashPreview.orEmpty(),
                                        style = KettuType.code.copy(fontSize = 11.5.sp, lineHeight = 16.sp),
                                        color = colors.ink2,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(colors.codeBlock)
                                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                            .padding(10.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 3. 可选附带在线主机的日志包与时间范围选择
            if (onlineHosts.isNotEmpty()) {
                item(key = "report_host_logs") {
                    SettingsGroupSection(
                        header = if (KettuStrings.isChinese()) "附带电脑诊断日志（可选）" else "Computer logs (optional)",
                        footer = if (KettuStrings.isChinese()) {
                            "由所选电脑自行打包指定时间段内的脱敏日志并随报告提交。"
                        } else {
                            "The selected computer packs its own sanitized logs for the chosen time range."
                        },
                    ) {
                        SettingsToggleRow(
                            title = if (KettuStrings.isChinese()) "附带一台在线电脑的日志包" else "Attach an online computer's logs",
                            subtitle = chosenOnlineHost?.second?.name,
                            icon = KettuIcon.Computer,
                            checked = attachHostLogs,
                            onCheckedChange = { attachHostLogs = it },
                        )
                        AnimatedVisibility(visible = attachHostLogs) {
                            Column {
                                if (onlineHosts.size > 1) {
                                    onlineHosts.forEach { (host, hostUi) ->
                                        SettingsRowDivider()
                                        val isSelected = chosenOnlineHost?.first?.id == host.id
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { selectedHostId = host.id }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            HostSystemIcon(system = hostUi.platform, size = 18.dp, tint = colors.ink)
                                            Text(
                                                text = hostUi.name,
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                                modifier = Modifier.weight(1f),
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            ConnectionStatusDot(state = hostUi.linkVisual, size = 7.dp)
                                            if (isSelected) {
                                                KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                                            }
                                        }
                                    }
                                }
                                SettingsRowDivider(startIndent = 14.dp)
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(14.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(
                                        text = if (KettuStrings.isChinese()) "电脑日志时间范围" else "Log time range",
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                    KettuSegmentedControl(
                                        options = listOf(
                                            ReportRange.HOUR to if (KettuStrings.isChinese()) "最近 1 小时" else "Last hour",
                                            ReportRange.TODAY to if (KettuStrings.isChinese()) "今天" else "Today",
                                            ReportRange.TWO_DAYS to if (KettuStrings.isChinese()) "最近 2 天" else "2 days",
                                        ),
                                        selected = selectedRange,
                                        onSelect = { selectedRange = it },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 4. 隐私透明说明卡片
            item(key = "report_privacy") {
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    backgroundColor = colors.card,
                    cornerRadius = 14.dp,
                    padding = PaddingValues(13.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.ShieldCheck, size = 18.dp, tint = colors.ok)
                        Text(
                            text = if (app.account.workspace != null) {
                                if (KettuStrings.isChinese()) "诊断摘要仅在本机生成。分享前，请检查内容并选择接收方。"
                                else "The summary stays on this phone. Review it before choosing where to share it."
                            } else if (KettuStrings.isChinese()) {
                                "隐私承诺：仅在你点击「发送报告」时才会打包提交。诊断包只记录连接状态、错误码与崩溃堆栈，绝不包含密钥、登录凭据或明文对话内容。"
                            } else {
                                "Privacy note: nothing is uploaded until you tap Send report. Bundles contain connection events, errors, and stack traces only—never keys, tokens, or message text."
                            },
                            style = KettuType.facts.copy(lineHeight = 19.sp),
                            color = colors.ink2,
                        )
                    }
                }
            }

            // 错误提示
            if (!errorMessage.isNullOrBlank()) {
                item(key = "report_error") {
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        backgroundColor = colors.dangerTint,
                        borderColor = colors.dangerBorder,
                        cornerRadius = 12.dp,
                        padding = PaddingValues(12.dp),
                    ) {
                        SelectionContainer {
                            Text(
                                text = errorMessage!!,
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                            )
                        }
                    }
                }
            }

            // 5. 发送与本地导出按钮区
            item(key = "report_actions") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (app.account.workspace == null) KettuButton(
                        text = if (sending) {
                            if (KettuStrings.isChinese()) "正在打包并发送…" else "Packing & sending…"
                        } else {
                            KettuStrings.t("Send report")
                        },
                        icon = if (sending) null else KettuIcon.Send,
                        style = KettuButtonStyle.Primary,
                        enabled = !sending && loadingScreenshotUris.isEmpty() && description.isNotBlank(),
                        onClick = { submitProblemReport() },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuButton(
                            text = if (KettuStrings.isChinese()) "导出并分享摘要" else "Export & share",
                            icon = KettuIcon.Share,
                            style = KettuButtonStyle.Subtle,
                            enabled = !sending,
                            onClick = {
                                scope.launch {
                                    val summary = buildExportSummary()
                                    val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_SUBJECT, "Tutti Android Diagnostic Report")
                                        putExtra(Intent.EXTRA_TEXT, summary)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    runCatching {
                                        context.startActivity(
                                            Intent.createChooser(shareIntent, KettuStrings.t("Share")).apply {
                                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                            },
                                        )
                                    }
                                }
                            },
                            modifier = Modifier.weight(1f),
                        )
                        KettuButton(
                            text = KettuStrings.t("Copy"),
                            icon = KettuIcon.Copy,
                            style = KettuButtonStyle.Subtle,
                            enabled = !sending,
                            onClick = {
                                scope.launch {
                                    val summary = buildExportSummary()
                                    clipboard.setText(AnnotatedString(summary))
                                    app.showToast(KettuStrings.t("Copied"))
                                }
                            },
                        )
                    }
                }
            }
        }
    }

    val activePreviewIndex = previewScreenshotIndex
    if (activePreviewIndex != null && screenshots.isNotEmpty()) {
        val viewerImages = remember(screenshots, langVersion) {
            screenshots.mapIndexed { index, shot ->
                ViewerImage(
                    id = "screenshot:${shot.id}",
                    mimeType = shot.mimeType,
                    bytes = shot.bytes,
                    title = KettuStrings.tf("Screenshot %lld", index + 1),
                    previewBytes = shot.thumbnailBytes,
                    load = { shot.bytes },
                )
            }
        }
        ImageViewerDialog(
            images = viewerImages,
            startIndex = activePreviewIndex.coerceIn(0, viewerImages.lastIndex),
            onDismiss = { previewScreenshotIndex = null },
        )
    }
}

/** 报告提交成功页面：大号绿勾 + KR-XXXXXX 编号 + 一键复制。 */
@Composable
private fun ReportSubmittedSuccessView(
    reportId: String,
    hostReportId: String?,
    onCopyId: (String) -> Unit,
    onDone: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        KettuCard(
            modifier = Modifier.fillMaxWidth(),
            cornerRadius = 18.dp,
            padding = PaddingValues(24.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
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
                    KettuIconView(icon = KettuIcon.CheckCircle, size = 30.dp, tint = colors.ok)
                }
                Text(
                    text = if (KettuStrings.isChinese()) "报告已发送" else "Report sent",
                    style = KettuType.pageTitle.copy(fontSize = 21.sp),
                    color = colors.ink,
                )
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                ) {
                    Text(
                        text = reportId,
                        style = KettuType.mono.copy(fontSize = 18.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                }
                if (!hostReportId.isNullOrBlank()) {
                    Text(
                        text = if (KettuStrings.isChinese()) "电脑日志编号：$hostReportId" else "Computer report ID: $hostReportId",
                        style = KettuType.code,
                        color = colors.ink3,
                    )
                }
                Text(
                    text = KettuStrings.t("Name this id in an issue so it can be found."),
                    style = KettuType.facts.copy(fontSize = 14.sp),
                    color = colors.ink3,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(6.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuButton(
                        text = KettuStrings.t("Copy id"),
                        icon = KettuIcon.Copy,
                        style = KettuButtonStyle.Subtle,
                        onClick = { onCopyId(reportId) },
                        modifier = Modifier.weight(1f),
                    )
                    KettuButton(
                        text = KettuStrings.t("Done"),
                        style = KettuButtonStyle.Primary,
                        onClick = onDone,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

internal fun formatReportFailure(error: Throwable, hostName: String? = null): String = when (error) {
    is ReportNotBuiltException,
    is ReportNotSubmittedException,
    is HostRpcException,
    -> formatProblemReportFailure(error, hostName ?: KettuStrings.t("Computer"))
    is AccountServiceException -> when (error.code) {
        "rate_limited" -> KettuStrings.t("Too many reports for now. Try again later.")
        "report_too_large" -> KettuStrings.t("The bundle is too large to send.")
        else -> KettuStrings.t("The report wasn't sent. Try again.")
    }
    is AccountNotSignedInException -> if (KettuStrings.isChinese()) {
        "请先在「你 › 账号」登录 Tutti 后再从这台设备发送报告。"
    } else {
        "Sign in to Tutti under You to send a report from this device."
    }
    is AccountNetworkException -> KettuStrings.t("Couldn't reach Kettu. Try again.")
    else -> error.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("The report wasn't sent. Try again.")
}
