package cn.sparkon.tutti.ui.requests

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AnnounceItemByItself
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.AnswerPauseScope
import cn.sparkon.tutti.ui.common.AnswerableItem
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import cn.sparkon.tutti.ui.common.filesText
import cn.sparkon.tutti.ui.common.isRejectRequestDecision
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.view
import cn.sparkon.tutti.ui.hosts.HostBanner
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.ThreadRequest

/**
 * True for requests that take over the bottom [RequestDock] in place of the composer.
 * Questions are answered inline in the thread, and pending code deliveries live in the
 * collapsible [PendingDeliveryDock] above the composer so typing stays unobstructed.
 */
internal val ThreadRequest.usesBlockingBottomDock: Boolean
    get() = this !is ThreadRequest.Questions && this !is ThreadRequest.BotDelivery

/** Partition of pending session requests into blocking dock requests and non-blocking deliveries. */
internal data class BottomDockRequestPartition(
    val blockingRequests: List<ThreadRequest>,
    val deliveries: List<ThreadRequest.BotDelivery>,
)

/** Splits [requests] into bottom-replacing blocking requests and collapsible delivery items. */
internal fun partitionBottomDockRequests(requests: List<ThreadRequest>): BottomDockRequestPartition {
    if (requests.isEmpty()) return BottomDockRequestPartition(emptyList(), emptyList())
    val blocking = ArrayList<ThreadRequest>(requests.size)
    val deliveries = ArrayList<ThreadRequest.BotDelivery>()
    for (req in requests) {
        when (req) {
            is ThreadRequest.Questions -> Unit
            is ThreadRequest.BotDelivery -> deliveries.add(req)
            else -> blocking.add(req)
        }
    }
    return BottomDockRequestPartition(blockingRequests = blocking, deliveries = deliveries)
}

/** Reconciled presentation state for the collapsible delivery dock above the composer. */
internal data class DeliveryDockUiState(
    val visible: Boolean,
    val expanded: Boolean,
    val activeIndex: Int,
    val selectedId: String?,
)

/**
 * Reconciles visibility, expansion, and active item selection for [PendingDeliveryDock]:
 * - Hidden and collapsed when no deliveries wait.
 * - Hidden and collapsed while any blocking approval/request takes priority; returns collapsed
 *   once the approval settles.
 * - Preserves [selectedId] across updates and rotation when still waiting, otherwise advances to
 *   the first waiting delivery.
 */
internal fun reconcileDeliveryDockState(
    deliveries: List<ThreadRequest.BotDelivery>,
    hasBlockingApproval: Boolean,
    expanded: Boolean,
    selectedId: String?,
): DeliveryDockUiState {
    if (deliveries.isEmpty()) {
        return DeliveryDockUiState(visible = false, expanded = false, activeIndex = 0, selectedId = null)
    }
    val matchedIndex = selectedId?.let { id -> deliveries.indexOfFirst { it.id == id } } ?: -1
    val activeIndex = if (matchedIndex >= 0) matchedIndex else 0
    val activeId = deliveries[activeIndex].id
    if (hasBlockingApproval) {
        return DeliveryDockUiState(
            visible = false,
            expanded = false,
            activeIndex = activeIndex,
            selectedId = activeId,
        )
    }
    return DeliveryDockUiState(
        visible = true,
        expanded = expanded,
        activeIndex = activeIndex,
        selectedId = activeId,
    )
}

/** Concise change summary for the collapsed single-row delivery bar (file count, else +/- lines). */
internal fun formatDeliveryChangeCount(delivery: BotDelivery): String? {
    val files = delivery.files ?: 0
    if (files > 0) return filesText(files)
    val added = delivery.added ?: 0
    val removed = delivery.removed ?: 0
    if (added <= 0 && removed <= 0) return null
    return buildList {
        if (added > 0) add("+$added")
        if (removed > 0) add("-$removed")
    }.joinToString(" ")
}

/**
 * Collapsible code delivery dock rendered above the composer while deliveries wait for user action.
 * Defaults to a single row (title, change count, and Review button) so the composer stays usable,
 * expands to the full delivery options protected by [AnswerPause], and collapses back without
 * mutating the delivery state.
 */
@Composable
internal fun PendingDeliveryDock(
    deliveries: List<ThreadRequest.BotDelivery>,
    pause: AnswerPause,
    expanded: Boolean,
    activeIndex: Int,
    draft: String,
    onToggleExpanded: (Boolean) -> Unit,
    onSelectIndex: (Int) -> Unit,
    onAnswer: (ThreadRequest.BotDelivery, String, Map<String, Any?>) -> Unit,
    modifier: Modifier = Modifier,
    failure: (ThreadRequest.BotDelivery) -> String? = { null },
    hostState: HostUiState? = null,
    sessionId: String? = null,
    host: HostModel? = null,
) {
    if (deliveries.isEmpty()) return
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val safeIndex = activeIndex.coerceIn(0, deliveries.lastIndex)
    val current = deliveries[safeIndex]
    val density = LocalDensity.current
    val imeBottomPx = WindowInsets.ime.getBottom(density)

    if (expanded) {
        pause.show(
            item = AnswerableItem(
                id = current.answerKey,
                // Always pause when another delivery shifts into view, whether settled remotely or here.
                mayFollowAnswer = false,
            ) {
                host != null && sessionId != null && host.answers.answeredHere(sessionId, current)
            },
            waiting = deliveries.map { it.answerKey },
            keyboardUp = imeBottomPx > 0,
        )
        pause.settle(moving = pause.whileWriting && imeBottomPx > 0, place = imeBottomPx)
    } else {
        pause.composer(draft = draft)
    }
    val pauseView = pause.view()
    if (expanded) {
        AnnounceItemByItself(pauseView, formatRequestHeaderHeadline(requestHeadline(current, hostState?.name)))
    }

    val screenHeightDp = LocalConfiguration.current.screenHeightDp
    val imeBottomDp = with(density) { imeBottomPx.toDp().value }
    val expandedCapDp = if (imeBottomPx > 0) 220f else 340f
    val expandedMaxHeight = minOf(
        expandedCapDp,
        (screenHeightDp - imeBottomDp - 180f).coerceAtLeast(140f),
    ).dp

    AnimatedContent(
        targetState = expanded,
        transitionSpec = {
            (fadeIn() togetherWith fadeOut()).using(SizeTransform(clip = false))
        },
        label = "pendingDeliveryDockState",
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp)
            .padding(top = 6.dp),
    ) { isExpanded ->
        if (!isExpanded) {
            CollapsedDeliveryRow(
                delivery = current,
                index = safeIndex,
                totalCount = deliveries.size,
                hostName = hostState?.name,
                onExpand = {
                    haptics.contextClick()
                    onToggleExpanded(true)
                },
            )
        } else {
            val bodyScrollState = rememberScrollState()
            LaunchedEffect(current.answerKey) {
                bodyScrollState.scrollTo(0)
            }
            val expandedShape = RoundedCornerShape(20.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = expandedMaxHeight)
                    .kettuGlass(
                        shape = expandedShape,
                        style = KettuGlassStyle.Tray,
                        borderColor = colors.attRing,
                        borderWidth = 1.dp,
                    ),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    // Header: icon, title, optional pager, and explicit Collapse control.
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .padding(top = 1.dp)
                                .size(24.dp)
                                .clip(RoundedCornerShape(7.dp))
                                .background(colors.attTint),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Pr,
                                size = 14.dp,
                                tint = colors.attDot,
                            )
                        }
                        Text(
                            text = formatRequestHeaderHeadline(requestHeadline(current, hostState?.name)),
                            style = KettuType.rowTitle.copy(fontSize = 15.sp),
                            color = colors.ink,
                            maxLines = REQUEST_HEADER_MAX_LINES,
                            overflow = TextOverflow.Ellipsis,
                            softWrap = true,
                            modifier = Modifier.weight(1f),
                        )
                        Row(
                            modifier = Modifier
                                .heightIn(min = 32.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.subtle)
                                .semantics(mergeDescendants = true) { role = Role.Button }
                                .clickable {
                                    haptics.contextClick()
                                    onToggleExpanded(false)
                                }
                                .padding(horizontal = 8.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Collapse"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink2,
                                maxLines = 1,
                                softWrap = false,
                            )
                            KettuIconView(
                                icon = KettuIcon.ChevronDown,
                                size = 13.dp,
                                tint = colors.ink3,
                            )
                        }
                    }

                    // Multi-delivery pager row when several deliveries wait at once.
                    if (deliveries.size > 1) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = current.entry.projectName,
                                style = KettuType.tag,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            RequestPagerBar(
                                index = safeIndex,
                                count = deliveries.size,
                                onPrev = {
                                    haptics.segmentTick()
                                    onSelectIndex((safeIndex - 1 + deliveries.size) % deliveries.size)
                                },
                                onNext = {
                                    haptics.segmentTick()
                                    onSelectIndex((safeIndex + 1) % deliveries.size)
                                },
                            )
                        }
                    }

                    // Scrollable delivery options body protected by AnswerPause (#687).
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f, fill = false)
                            .dropsPausedTaps(pause)
                            .verticalScroll(bodyScrollState),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        AnimatedContent(
                            targetState = current,
                            transitionSpec = { fadeIn() togetherWith fadeOut() },
                            contentKey = { it.answerKey },
                            label = "pendingDeliveryBody",
                        ) { req ->
                            AnswerPauseScope(pauseView) {
                                val guardedAnswer: (String, Map<String, Any?>) -> Unit = answer@{ decision, payload ->
                                    if (pauseView.pause.active) return@answer
                                    if (isRejectRequestDecision(decision)) {
                                        haptics.reject()
                                    } else {
                                        haptics.confirm()
                                    }
                                    onAnswer(req, decision, payload)
                                }
                                BotDeliveryRequestBody(
                                    request = req,
                                    compact = false,
                                    onAnswer = guardedAnswer,
                                    showResourceRow = false,
                                )
                            }
                        }

                        failure(current)?.let { HostBanner(text = it) }
                    }
                }
            }
        }
    }
}

/** Single-row collapsed delivery strip above the composer: title, change count, and Review action. */
@Composable
private fun CollapsedDeliveryRow(
    delivery: ThreadRequest.BotDelivery,
    index: Int,
    totalCount: Int,
    hostName: String?,
    onExpand: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    val title = formatRequestHeaderHeadline(requestHeadline(delivery, hostName))
    val changeCount = formatDeliveryChangeCount(delivery.entry.delivery)
    val reviewLabel = KettuStrings.t("Review (delivery)")

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 42.dp)
            .clip(shape)
            .background(colors.card)
            .border(1.dp, colors.attRing, shape)
            .clickable(
                role = Role.Button,
                onClickLabel = reviewLabel,
                onClick = onExpand,
            )
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(22.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(colors.attTint),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Pr,
                size = 13.dp,
                tint = colors.attDot,
            )
        }

        Text(
            text = title,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )

        if (totalCount > 1) {
            Text(
                text = "${index + 1}/$totalCount",
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                color = colors.att,
                maxLines = 1,
                softWrap = false,
            )
        }

        if (changeCount != null) {
            Text(
                text = changeCount,
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium).tabular,
                color = colors.ink3,
                maxLines = 1,
                softWrap = false,
            )
        }

        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .background(colors.attTint)
                .padding(horizontal = 8.dp, vertical = 4.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = reviewLabel,
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.att,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}
