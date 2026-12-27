package cn.sparkon.tutti.ui.newsession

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.formatShortAgo
import cn.sparkon.tutti.ui.home.projectDisplayName
import cn.sparkon.tutti.ui.main.pickerConnection
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.waitsForTasks
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService
import kotlin.random.Random

/** Recent artifact item across online computers for the New Session latest artifacts row. */
internal data class NewSessionArtifactItem(
    val host: HostModel,
    val hostState: HostUiState,
    val artifact: ArtifactSummary,
) {
    val key: String get() = "${host.id}/${artifact.id}"
}

/**
 * Compact inline v21 hero opening: 30dp shaded fox beside the moment-aware serif greeting
 * (matches iOS `NewSessionHero.swift` & `screens/g2-new/_nx-top.html`).
 */
@Composable
internal fun NewSessionHero(
    hosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    profileName: String?,
    nowMs: Long,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val seed = remember { Random.nextInt(1000) }
    val greeting = remember(hosts, hostStates, profileName, nowMs / 60_000L, seed) {
        val anyLoaded = hosts.any { hostStates[it.id]?.loaded == true }
        val lastStarted = hosts.flatMap { hostStates[it.id]?.visibleSessions.orEmpty() }
            .filter { it.origin == SessionOrigin.USER }
            .maxOfOrNull { it.createdAt }
        NewSessionGreetingLogic.greetingLine(
            nowMs = nowMs,
            lastStartedMs = lastStarted ?: if (anyLoaded) null else 0.0,
            profileName = profileName,
            seed = seed,
        )
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 18.dp, end = 18.dp, top = 12.dp, bottom = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuBrandIcon(size = 30.dp, elevated = false)
        Text(
            text = greeting,
            style = KettuType.proseGreeting.copy(fontSize = 22.sp, lineHeight = 28.sp),
            color = colors.ink,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .weight(1f)
                .semantics { heading() },
        )
    }
}

/**
 * Pick up where you left off: horizontal cards for the user's latest three sessions across ALL
 * paired computers (independent of the selected computer below), matching iOS `PickUpList`.
 */
@Composable
internal fun NewSessionPickUpRow(
    hosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    nowMs: Long,
    onOpenSession: (hostId: String, sessionId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val items = remember(hosts, hostStates) {
        LazyListKeyUtils.deduplicateByKey(
            hosts.flatMap { host ->
                val st = hostStates[host.id] ?: return@flatMap emptyList()
                st.visibleSessions
                    .filter { it.origin == SessionOrigin.USER && it.parentId == null && !st.isSessionArchived(it.id) }
                    .map { Triple(host, st, it) }
            }.sortedByDescending { it.third.updatedAt },
        ) { "${it.first.id}/${it.third.id}" }.take(3)
    }
    if (items.isEmpty()) return
    val several = hosts.size > 1

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = KettuStrings.t("Pick up where you left off"),
            style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
            modifier = Modifier
                .padding(horizontal = 18.dp)
                .semantics { heading() },
        )
        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(items, key = { "pickup/${it.first.id}/${it.third.id}" }) { (host, st, summary) ->
                PickUpSessionCard(
                    hostState = st,
                    summary = summary,
                    several = several,
                    nowMs = nowMs,
                    onClick = { onOpenSession(host.id, summary.id) },
                )
            }
        }
    }
}

@Composable
private fun PickUpSessionCard(
    hostState: HostUiState,
    summary: SessionSummary,
    several: Boolean,
    nowMs: Long,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(15.dp)
    val projectLabel = if (summary.scratch) {
        KettuStrings.t("No project")
    } else {
        hostState.projectDisplayName(summary.projectPath)
    }

    Column(
        modifier = Modifier
            .width(224.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            AgentMark(agentId = summary.agentId, size = 16.dp)
            Text(
                text = summary.displayTitle,
                style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (several) {
                HostSystemIcon(system = hostState.platform, size = 11.dp, tint = colors.faint)
            }
        }

        when {
            summary.status == SessionStatus.AWAITING_PERMISSION || summary.permissionCount > 0 -> {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    AttentionDot(size = 6.dp)
                    Text(
                        text = KettuStrings.tf("Waiting · %@", projectLabel),
                        style = KettuType.tag.copy(fontSize = 12.sp),
                        color = colors.att,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            summary.waitsForTasks -> {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    BackgroundTasksMark(session = summary, size = 10.dp)
                    Text(
                        text = BackgroundWords.of(summary).orEmpty(),
                        style = KettuType.tag.copy(fontSize = 12.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            summary.status == SessionStatus.RUNNING || summary.status == SessionStatus.STARTING -> {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    DotMatrix(size = 10.dp, color = colors.fox, animated = true)
                    Text(
                        text = KettuStrings.tf("Working · %@", projectLabel),
                        style = KettuType.tag.copy(fontSize = 12.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            summary.status == SessionStatus.FAILED || summary.attention == SessionAttention.ERROR -> {
                Text(
                    text = KettuStrings.tf("Error · %@", projectLabel),
                    style = KettuType.tag.copy(fontSize = 12.sp),
                    color = colors.danger,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            summary.status == SessionStatus.AUTH_REQUIRED -> {
                Text(
                    text = KettuStrings.tf("Sign in · %@", projectLabel),
                    style = KettuType.tag.copy(fontSize = 12.sp),
                    color = colors.att,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            else -> {
                Text(
                    text = "$projectLabel · ${formatShortAgo(summary.updatedAt, nowMs)}",
                    style = KettuType.tag.copy(fontSize = 12.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * Latest artifacts preview row (`screens/g2-new/_nx-arts.html`): shows recent non-deleted
 * artifacts across online computers with a trailing "View all ›" action.
 */
@Composable
internal fun NewSessionLatestArtifactsRow(
    artifacts: List<NewSessionArtifactItem>,
    nowMs: Long,
    onOpenArtifact: (hostId: String, artifactId: String) -> Unit,
    onViewAll: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (artifacts.isEmpty()) return
    val colors = Palette.colors

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Latest artifacts"),
                style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
                modifier = Modifier
                    .weight(1f)
                    .semantics { heading() },
            )
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(onClick = onViewAll)
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = KettuStrings.t("View all"),
                    style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                    color = colors.control,
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
            }
        }

        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(artifacts, key = { it.key }) { item ->
                val shape = RoundedCornerShape(15.dp)
                val (icon, tint, bg) = when (item.artifact.kind) {
                    ArtifactKind.CANVAS -> Triple(KettuIcon.Shapes, colors.violet, colors.violetTint)
                    ArtifactKind.WEB -> Triple(KettuIcon.Browser, colors.control, colors.controlTint)
                    ArtifactKind.DOCUMENT -> Triple(KettuIcon.Doc, colors.ink2, colors.subtle)
                    ArtifactKind.SLIDES -> Triple(KettuIcon.Slides, colors.warning, colors.warningTint)
                    ArtifactKind.SHEET -> Triple(KettuIcon.Table, colors.ok, colors.successTint)
                    ArtifactKind.DIAGRAM -> {
                        val pal = cn.sparkon.tutti.ui.artifacts.artifactKindPalette(ArtifactKind.DIAGRAM)
                        Triple(KettuIcon.Flowchart, pal.color, pal.tint)
                    }
                    ArtifactKind.UNKNOWN -> Triple(KettuIcon.Artifacts, colors.ink2, colors.subtle)
                }
                val projectLabel = if (item.artifact.scratch) {
                    KettuStrings.t("No project")
                } else {
                    item.hostState.projectDisplayName(item.artifact.project)
                }
                Column(
                    modifier = Modifier
                        .width(204.dp)
                        .clip(shape)
                        .background(colors.card)
                        .border(0.5.dp, colors.line, shape)
                        .clickable { onOpenArtifact(item.host.id, item.artifact.id) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(24.dp)
                                .clip(RoundedCornerShape(7.dp))
                                .background(bg),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = icon, size = 14.dp, tint = tint)
                        }
                        Text(
                            text = item.artifact.title.ifBlank { KettuStrings.t("Untitled") },
                            style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    Text(
                        text = "$projectLabel · ${formatShortAgo(item.artifact.updatedAt, nowMs)}",
                        style = KettuType.tag.copy(fontSize = 12.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/**
 * Shown in New Session when no computer is paired or no paired computer is currently connected
 * (explicitly surfaces `"Update Kettu on this computer to connect"` instead of generic Offline).
 */
@Composable
internal fun NewSessionNoHostCard(
    pairedHosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String = Relay.MAIN,
    nowMs: Long,
    onAddComputer: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (pairedHosts.isEmpty()) {
        KettuCard(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            cornerRadius = 16.dp,
            padding = PaddingValues(18.dp),
        ) {
            Text(
                text = KettuStrings.t("Pair a computer first"),
                style = KettuType.rowTitle,
                color = colors.ink,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = KettuStrings.t("Sessions run on your computer. Add one to start working."),
                style = KettuType.facts,
                color = colors.ink3,
            )
            Spacer(Modifier.height(14.dp))
            KettuButton(
                text = KettuStrings.t("Add a computer"),
                icon = KettuIcon.Plus,
                onClick = onAddComputer,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        return
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = KettuStrings.t("No computer is connected"),
            style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
        KettuCard(
            modifier = Modifier.fillMaxWidth(),
            cornerRadius = 16.dp,
            padding = PaddingValues(0.dp),
        ) {
            pairedHosts.forEachIndexed { index, host ->
                val st = hostStates[host.id]
                val needsUpdate = st?.needsKettuUpdate == true
                if (index > 0) {
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = colors.lineSubtle,
                        modifier = Modifier.padding(start = 46.dp),
                    )
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    HostSystemIcon(system = st?.platform, size = 18.dp, tint = colors.faint)
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = st?.name ?: host.knownHost.name,
                            style = KettuType.rowTitle.copy(fontSize = 15.sp),
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val reason = when {
                            needsUpdate -> KettuStrings.t("Update Kettu on this computer to connect")
                            st != null -> st.pickerConnection(regionSnapshot, relayMain, nowMs)
                            else -> KettuStrings.t("Offline")
                        }
                        Text(
                            text = reason,
                            style = KettuType.facts,
                            color = if (needsUpdate) colors.warning else colors.ink3,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (!needsUpdate) {
                        KettuButton(
                            text = KettuStrings.t("Retry"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            onClick = { host.remote?.retry() },
                        )
                    }
                }
            }
        }
    }
}
