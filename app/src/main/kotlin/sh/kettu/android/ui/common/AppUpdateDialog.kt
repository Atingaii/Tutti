package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.AppUpdateController
import cn.sparkon.tutti.system.AppUpdateState
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.update.AndroidReleaseInfo
import java.util.Locale

/**
 * Kettu Android 全局应用内更新对话框：
 * 展示版本号、安装包大小、中英文更新亮点、实时下载进度、SHA-256 校验与系统安装权限引导。
 */
@Composable
fun AppUpdateDialogHost(updater: AppUpdateController) {
    val _lang = LocalLanguageVersion.current
    val visible by updater.dialogVisible.collectAsState()
    val state by updater.state.collectAsState()
    val knownRelease by updater.availableRelease.collectAsState()
    if (!visible) return

    val release: AndroidReleaseInfo? = when (val s = state) {
        is AppUpdateState.Available -> s.release
        is AppUpdateState.Downloading -> s.release
        is AppUpdateState.Verifying -> s.release
        is AppUpdateState.NeedsInstallPermission -> s.release
        is AppUpdateState.ReadyToInstall -> s.release
        is AppUpdateState.Failed -> s.release ?: knownRelease
        else -> knownRelease
    }
    if (release == null && state !is AppUpdateState.Failed) return

    val colors = Palette.colors
    val zh = KettuStrings.isChinese()
    val busy = state is AppUpdateState.Downloading || state is AppUpdateState.Verifying

    Dialog(
        onDismissRequest = { updater.dismissDialog() },
        properties = DialogProperties(dismissOnBackPress = !busy, dismissOnClickOutside = !busy),
    ) {
        Surface(
            shape = RoundedCornerShape(22.dp),
            color = colors.card,
            tonalElevation = 0.dp,
            modifier = Modifier
                .fillMaxWidth()
                .border(0.5.dp, colors.line, RoundedCornerShape(22.dp)),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                // Header brand icon and version badge
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    KettuBrandIcon(size = 42.dp, elevated = false)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = if (zh) "发现新版本" else "Update available",
                            style = KettuType.navTitle.copy(fontSize = 17.sp),
                            color = colors.ink,
                        )
                        if (release != null) {
                            Spacer(Modifier.height(2.dp))
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                KettuTag(
                                    text = "v${release.version}",
                                    color = colors.primaryInk,
                                    background = colors.primaryBg,
                                )
                                val meta = buildString {
                                    append("v${BuildConfig.VERSION_NAME} → v${release.version}")
                                    if (release.sizeBytes > 0L) {
                                        append(" · ${formatApkSize(release.sizeBytes)}")
                                    }
                                }
                                Text(
                                    text = meta,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                }

                // 更新亮点说明（自动匹配中英文段落）
                val highlights = release?.localizedHighlights(zh).orEmpty()
                if (highlights.isNotEmpty() && state !is AppUpdateState.NeedsInstallPermission) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 220.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.subtle)
                            .verticalScroll(rememberScrollState())
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        highlights.forEach { item ->
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.Top,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .padding(top = 7.dp)
                                        .size(5.dp)
                                        .clip(CircleShape)
                                        .background(colors.control),
                                )
                                Text(
                                    text = item,
                                    style = KettuType.facts.copy(lineHeight = 19.sp),
                                    color = colors.ink2,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                }

                // 不同阶段的状态反馈区与操作按钮
                when (val s = state) {
                    is AppUpdateState.Downloading -> {
                        val pct = (s.progress * 100f).toInt().coerceIn(0, 100)
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = if (zh) "正在下载安装包…" else "Downloading update…",
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                                Text(
                                    text = if (s.totalBytes > 0L) {
                                        "${formatApkSize(s.downloadedBytes)} / ${formatApkSize(s.totalBytes)} ($pct%)"
                                    } else {
                                        formatApkSize(s.downloadedBytes)
                                    },
                                    style = KettuType.mono.copy(fontSize = 12.sp),
                                    color = colors.ink3,
                                )
                            }
                            LinearProgressIndicator(
                                progress = { s.progress },
                                color = colors.control,
                                trackColor = colors.subtle,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(6.dp)
                                    .clip(RoundedCornerShape(999.dp)),
                            )
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuButton(
                                text = if (zh) "后台下载" else "Hide",
                                style = KettuButtonStyle.Subtle,
                                onClick = { updater.dismissDialog() },
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = if (zh) "取消" else "Cancel",
                                style = KettuButtonStyle.Danger,
                                onClick = { updater.cancelDownload() },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }

                    is AppUpdateState.Verifying -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .padding(12.dp),
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = colors.control,
                            )
                            Text(
                                text = if (zh) "正在校验安装包 SHA-256 完整性…" else "Verifying package SHA-256 integrity…",
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                    }

                    is AppUpdateState.NeedsInstallPermission -> {
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.primaryBg)
                                .padding(12.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Shield, size = 18.dp, tint = colors.primaryInk)
                            Text(
                                text = if (zh) {
                                    "安装包已校验通过。请在系统设置中开启“允许安装来自 Tutti 的应用”，开启后返回本页面将自动开始安装。"
                                } else {
                                    "The update is verified. Allow installs from Tutti in Android Settings, then return here to install."
                                },
                                style = KettuType.facts.copy(lineHeight = 19.sp),
                                color = colors.ink,
                            )
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = if (zh) "前往开启安装权限" else "Allow installs",
                                icon = KettuIcon.External,
                                onClick = { updater.openInstallPermissionSettings() },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            KettuButton(
                                text = if (zh) "稍后再说" else "Not now",
                                style = KettuButtonStyle.Subtle,
                                onClick = { updater.dismissDialog() },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    is AppUpdateState.ReadyToInstall -> {
                        Text(
                            text = if (zh) {
                                "新版本已下载并通过 SHA-256 校验，点击下方按钮即可覆盖升级（保留已有账号与电脑配对）。"
                            } else {
                                "Downloaded and verified with SHA-256. Tap below to install over the current version."
                            },
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = if (zh) "立即安装 v${s.release.version}" else "Install v${s.release.version}",
                                icon = KettuIcon.Download,
                                onClick = { updater.retryInstall() },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            KettuButton(
                                text = if (zh) "稍后再说" else "Later",
                                style = KettuButtonStyle.Subtle,
                                onClick = { updater.dismissDialog() },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    is AppUpdateState.Failed -> {
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.dangerTint)
                                .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(12.dp))
                                .padding(12.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.AlertCircle, size = 18.dp, tint = colors.dangerStrong)
                            SelectionContainer(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = s.message,
                                    style = KettuType.facts,
                                    color = colors.dangerStrong,
                                )
                            }
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuButton(
                                text = if (zh) "关闭" else "Close",
                                style = KettuButtonStyle.Subtle,
                                onClick = { updater.dismissDialog() },
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = if (zh) "重试" else "Retry",
                                onClick = { updater.retryInstall() },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }

                    else -> {
                        if (release != null) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuButton(
                                    text = if (zh) "立即更新" else "Update now",
                                    icon = KettuIcon.Download,
                                    onClick = { updater.downloadAndInstall(release) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuButton(
                                        text = if (zh) "跳过此版本" else "Skip version",
                                        style = KettuButtonStyle.Subtle,
                                        onClick = { updater.skipVersion(release.version) },
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = if (zh) "稍后再说" else "Later",
                                        style = KettuButtonStyle.Subtle,
                                        onClick = { updater.dismissDialog() },
                                        modifier = Modifier.weight(1f),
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

/** Format an APK byte count as human-readable B / KB / MB text. */
internal fun formatApkSize(bytes: Long): String {
    if (bytes < 0L) return ""
    if (bytes < 1024L) return "$bytes B"
    val mb = bytes / (1024.0 * 1024.0)
    return if (mb >= 1.0) {
        String.format(Locale.US, "%.1f MB", mb)
    } else {
        String.format(Locale.US, "%.0f KB", bytes / 1024.0)
    }
}
