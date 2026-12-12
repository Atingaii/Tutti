package cn.sparkon.tutti.ui.genui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.quantizedPingPongPhase
import cn.sparkon.tutti.ui.common.remember30FpsTimeMsState
import cn.sparkon.tutti.ui.common.KettuMarkdown
import sh.kettu.kit.client.genUiDismiss
import sh.kettu.kit.client.genUiPromote
import sh.kettu.kit.client.genUiSaveState
import sh.kettu.kit.client.genUiSubmit
import sh.kettu.kit.model.GenUiEntry
import sh.kettu.kit.model.GenUiMode
import sh.kettu.kit.model.GenUiNode
import sh.kettu.kit.model.GenUiState
import sh.kettu.kit.model.GenUiStatus
import sh.kettu.kit.model.GenUiValue
import sh.kettu.kit.model.encodeGenUiState
import sh.kettu.kit.model.evalGenUiExpr
import sh.kettu.kit.model.interpolateGenUiText

private const val GENUI_SAVE_DEBOUNCE_MS = 400L

@OptIn(ExperimentalSerializationApi::class)
private val CopyPrettyJson = Json {
    prettyPrint = true
    prettyPrintIndent = "  "
}

/**
 * Connected thread entry card for an in-session GenUI card (Tier-1 declarative spec & Tier-2 HTML).
 *
 * Strictly follows Style A:
 * - Pure neutral clean card surface (`colors.card`) with `0.5dp` neutral hairline border (`colors.line`)
 * - Zero left orange accent stripe
 * - Quiet `7dp` fox-orange pulsing dot beside status text when `status == waiting`
 * - Compact recessed neutral summary bar when `submitted` or `dismissed` (tap to expand details)
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GenUiTimelineCard(
    entry: GenUiEntry,
    sessionId: String,
    host: HostModel,
    isOnline: Boolean,
    onOpenArtifact: (String) -> Unit,
    onToast: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current

    var draftState by remember(entry.id) { mutableStateOf(entry.state) }
    var busy by remember(entry.id) { mutableStateOf(false) }
    var promoting by remember(entry.id) { mutableStateOf(false) }
    var errorMessage by remember(entry.id) { mutableStateOf<String?>(null) }
    var settledExpanded by rememberSaveable(entry.id) { mutableStateOf(false) }
    var localArtifactId by rememberSaveable(entry.id) { mutableStateOf(entry.artifactId) }
    var saveJob by remember(entry.id) { mutableStateOf<Job?>(null) }

    val remoteStateJson = remember(entry.state) { encodeGenUiState(entry.state).toString() }
    var lastRemoteJson by remember(entry.id) { mutableStateOf(remoteStateJson) }

    // Synchronize local draft when the host updates the entry state in place.
    LaunchedEffect(remoteStateJson) {
        if (remoteStateJson != lastRemoteJson) {
            lastRemoteJson = remoteStateJson
            draftState = entry.state
        }
    }

    LaunchedEffect(entry.artifactId) {
        if (!entry.artifactId.isNullOrBlank()) {
            localArtifactId = entry.artifactId
        }
    }

    DisposableEffect(entry.id) {
        onDispose { saveJob?.cancel() }
    }

    val readOnly = entry.status.isSettled
    val effectiveArtifactId = entry.artifactId?.takeIf { it.isNotBlank() } ?: localArtifactId

    fun scheduleSave(nextState: GenUiState) {
        if (!isOnline || readOnly) return
        saveJob?.cancel()
        saveJob = scope.launch {
            delay(GENUI_SAVE_DEBOUNCE_MS)
            runCatching {
                host.client.genUiSaveState(sessionId = sessionId, entryId = entry.id, state = nextState)
            }
        }
    }

    fun handleFieldChange(key: String, value: GenUiValue) {
        errorMessage = null
        val next = LinkedHashMap(draftState).apply { put(key, value) }
        draftState = next
        scheduleSave(next)
    }

    fun handleHtmlSaveState(nextState: GenUiState) {
        errorMessage = null
        draftState = nextState
        scheduleSave(nextState)
    }

    fun handleReset() {
        val base = entry.initialState ?: entry.state
        draftState = base
        errorMessage = null
        scheduleSave(base)
    }

    fun handleDismiss() {
        if (busy || !isOnline) return
        saveJob?.cancel()
        busy = true
        errorMessage = null
        scope.launch {
            try {
                host.client.genUiDismiss(sessionId = sessionId, entryId = entry.id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                errorMessage = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Action failed")
            } finally {
                busy = false
            }
        }
    }

    fun handleSubmitRaw(
        action: String,
        label: String?,
        summary: String?,
        state: GenUiState,
        payload: GenUiState? = null,
    ) {
        if (busy) return
        if (!isOnline) {
            errorMessage = KettuStrings.t("Host is offline")
            return
        }
        saveJob?.cancel()
        busy = true
        errorMessage = null
        scope.launch {
            try {
                host.client.genUiSubmit(
                    sessionId = sessionId,
                    entryId = entry.id,
                    action = action,
                    state = state,
                    label = label,
                    summary = summary,
                    payload = payload,
                )
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                errorMessage = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Action failed")
            } finally {
                busy = false
            }
        }
    }

    fun handleButton(button: GenUiNode.Button) {
        when (button.behavior) {
            GenUiNode.ButtonBehavior.RESET -> handleReset()
            GenUiNode.ButtonBehavior.COPY -> {
                val copyExpr = button.copyExpr
                val copyText = button.copyText
                val text = when {
                    copyExpr != null -> evalGenUiExpr(copyExpr, draftState)?.displayString().orEmpty()
                    copyText != null -> interpolateGenUiText(copyText, draftState)
                    else -> CopyPrettyJson.encodeToString(JsonObject.serializer(), encodeGenUiState(draftState))
                }
                clipboard.setText(AnnotatedString(text))
                onToast(KettuStrings.t("Copied"))
            }
            GenUiNode.ButtonBehavior.SUBMIT -> {
                val summarySource = button.summaryTemplate ?: entry.spec?.footer?.summaryTemplate
                val summary = summarySource?.let { interpolateGenUiText(it, draftState).trim() }?.takeIf { it.isNotEmpty() }
                val label = interpolateGenUiText(button.label, draftState).trim().takeIf { it.isNotEmpty() }
                handleSubmitRaw(
                    action = button.actionId,
                    label = label,
                    summary = summary,
                    state = draftState,
                )
            }
        }
    }

    fun handlePromoteOrOpen() {
        val existing = effectiveArtifactId
        if (!existing.isNullOrBlank()) {
            onOpenArtifact(existing)
            return
        }
        if (promoting || !isOnline) return
        promoting = true
        errorMessage = null
        scope.launch {
            try {
                val result = host.client.genUiPromote(sessionId = sessionId, entryId = entry.id)
                localArtifactId = result.artifactId
                onToast(KettuStrings.t("Saved as Artifact"))
                onOpenArtifact(result.artifactId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                errorMessage = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Could not save as Artifact")
            } finally {
                promoting = false
            }
        }
    }

    val renderCtx = remember(draftState, readOnly, busy, isOnline) {
        GenUiRenderContext(
            state = draftState,
            readOnly = readOnly,
            busy = busy,
            onChange = ::handleFieldChange,
            onButton = ::handleButton,
        )
    }

    // Compact recessed neutral summary bar for settled (submitted / dismissed) cards.
    if (entry.status.isSettled) {
        val isSubmitted = entry.status == GenUiStatus.SUBMITTED
        val summaryText = if (isSubmitted) {
            entry.submission?.summary?.takeIf { it.isNotBlank() }
                ?: entry.submission?.label?.takeIf { it.isNotBlank() }
                ?: entry.submission?.action?.takeIf { it.isNotBlank() }
                ?: KettuStrings.t("Submitted")
        } else {
            KettuStrings.t("Dismissed")
        }
        val barShape = RoundedCornerShape(10.dp)
        Column(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .clip(barShape)
                .background(colors.codeBlock)
                .border(0.5.dp, colors.lineSubtle, barShape),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { settledExpanded = !settledExpanded }
                    .padding(horizontal = 12.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(
                    icon = if (isSubmitted) KettuIcon.CheckCircle else KettuIcon.XCircle,
                    size = 15.dp,
                    tint = if (isSubmitted) colors.success else colors.ink3,
                )
                Text(
                    text = entry.title.ifBlank { KettuStrings.t("Interactive UI") },
                    style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = "·",
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                Text(
                    text = summaryText,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = if (settledExpanded) KettuStrings.t("Collapse") else KettuStrings.t("Expand"),
                        style = KettuType.tag.copy(fontSize = 11.5.sp),
                        color = colors.ink3,
                    )
                    KettuIconView(
                        icon = if (settledExpanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                        size = 12.dp,
                        tint = colors.ink3,
                    )
                }
            }

            AnimatedVisibility(
                visible = settledExpanded,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(colors.card)
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        GenUiBodyContent(
                            entry = entry,
                            draftState = draftState,
                            readOnly = true,
                            renderCtx = renderCtx,
                            onHtmlSaveState = {},
                            onHtmlSubmit = {},
                            onHtmlDismiss = {},
                        )
                        if (!effectiveArtifactId.isNullOrBlank()) {
                            KettuButton(
                                text = KettuStrings.t("Open Artifact"),
                                icon = KettuIcon.Artifacts,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = { onOpenArtifact(effectiveArtifactId) },
                            )
                        }
                    }
                }
            }
        }
        return
    }

    val isWaiting = entry.status == GenUiStatus.WAITING
    val footerActions = entry.spec?.footer?.actions.orEmpty()
    val footerSummary = entry.spec?.footer?.summaryTemplate
        ?.let { interpolateGenUiText(it, draftState).trim() }
        ?.takeIf { it.isNotEmpty() }
    val showFooter = footerActions.isNotEmpty() || footerSummary != null || isWaiting
    val canReset = entry.initialState != null &&
        encodeGenUiState(draftState) != encodeGenUiState(entry.initialState!!)
    val showPromote = entry.mode == GenUiMode.HTML || !effectiveArtifactId.isNullOrBlank()

    // Style A: pure neutral card surface, 0.5dp hairline neutral border, zero left orange stripe.
    val cardShape = RoundedCornerShape(14.dp)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp)
            .clip(cardShape)
            .background(colors.card)
            .border(0.5.dp, colors.line, cardShape),
    ) {
        // Card header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 14.dp, end = 14.dp, top = 13.dp, bottom = 9.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = entry.title.ifBlank { KettuStrings.t("Interactive UI") },
                    style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                val subtitle = entry.spec?.subtitle?.takeIf { it.isNotBlank() }
                if (subtitle != null) {
                    Text(
                        text = interpolateGenUiText(subtitle, draftState),
                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                        color = colors.ink2,
                    )
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (isWaiting) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.padding(top = 2.dp),
                    ) {
                        GenUiWaitingPulseDot()
                        Text(
                            text = KettuStrings.t("Waiting"),
                            style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                            color = colors.att,
                        )
                    }
                }
                if (canReset) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .clickable(enabled = !busy) { handleReset() },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Undo, size = 15.dp, tint = colors.iconInk)
                    }
                }
                if (showPromote) {
                    val hasArtifact = !effectiveArtifactId.isNullOrBlank()
                    val chipShape = RoundedCornerShape(7.dp)
                    Row(
                        modifier = Modifier
                            .clip(chipShape)
                            .background(colors.subtle)
                            .border(0.5.dp, colors.lineSubtle, chipShape)
                            .clickable(enabled = !promoting && (hasArtifact || isOnline)) {
                                handlePromoteOrOpen()
                            }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(
                            icon = if (hasArtifact) KettuIcon.External else KettuIcon.Artifacts,
                            size = 13.dp,
                            tint = colors.ink2,
                        )
                        Text(
                            text = when {
                                promoting -> KettuStrings.t("Saving…")
                                hasArtifact -> KettuStrings.t("Open Artifact")
                                else -> KettuStrings.t("Save as Artifact")
                            },
                            style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                        )
                    }
                }
            }
        }

        // Card body (Tier-1 declarative nodes or Tier-2 sandboxed HTML)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(
                    start = if (entry.mode == GenUiMode.HTML) 0.dp else 14.dp,
                    end = if (entry.mode == GenUiMode.HTML) 0.dp else 14.dp,
                    top = 2.dp,
                    bottom = if (showFooter) 12.dp else 14.dp,
                ),
        ) {
            GenUiBodyContent(
                entry = entry,
                draftState = draftState,
                readOnly = readOnly,
                renderCtx = renderCtx,
                onHtmlSaveState = ::handleHtmlSaveState,
                onHtmlSubmit = { ev ->
                    handleSubmitRaw(
                        action = ev.action,
                        label = ev.label,
                        summary = ev.summary,
                        state = ev.state,
                        payload = ev.payload,
                    )
                },
                onHtmlDismiss = ::handleDismiss,
            )
        }

        // Inline error message (if an RPC fails)
        if (!errorMessage.isNullOrBlank()) {
            val errShape = RoundedCornerShape(8.dp)
            SelectionContainer(modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = errorMessage!!,
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.danger,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 14.dp, end = 14.dp, bottom = 10.dp)
                        .clip(errShape)
                        .background(colors.dangerTint)
                        .border(0.5.dp, colors.dangerBorder, errShape)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                )
            }
        }

        // Card footer
        if (showFooter) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle.copy(alpha = 0.45f))
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (footerSummary != null) {
                    Text(
                        text = footerSummary,
                        style = KettuType.facts.copy(fontSize = 12.sp, fontFeatureSettings = "tnum"),
                        color = colors.ink2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (isWaiting || footerActions.isNotEmpty()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        if (isWaiting) {
                            KettuButton(
                                text = KettuStrings.t("Dismiss"),
                                style = KettuButtonStyle.Ghost,
                                compact = true,
                                enabled = !busy && isOnline,
                                onClick = ::handleDismiss,
                            )
                        }
                        if (footerActions.isNotEmpty()) {
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                modifier = Modifier.weight(1f),
                            ) {
                                footerActions.forEach { btn ->
                                    GenUiButtonView(button = btn, ctx = renderCtx)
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
private fun GenUiBodyContent(
    entry: GenUiEntry,
    draftState: GenUiState,
    readOnly: Boolean,
    renderCtx: GenUiRenderContext,
    onHtmlSaveState: (GenUiState) -> Unit,
    onHtmlSubmit: (GenUiHtmlSubmitEvent) -> Unit,
    onHtmlDismiss: () -> Unit,
) {
    val colors = Palette.colors
    when {
        entry.mode == GenUiMode.HTML && !entry.html.isNullOrBlank() -> {
            GenUiHtmlSandbox(
                entryId = entry.id,
                html = entry.html!!,
                initialHeightPx = entry.height,
                state = draftState,
                readOnly = readOnly,
                onSaveState = onHtmlSaveState,
                onSubmit = onHtmlSubmit,
                onDismiss = onHtmlDismiss,
            )
        }
        entry.spec != null -> {
            GenUiNodeList(nodes = entry.spec!!.body, ctx = renderCtx)
        }
        !entry.fallbackMarkdown.isNullOrBlank() -> {
            KettuMarkdown(markdown = entry.fallbackMarkdown!!)
        }
        else -> {
            Text(
                text = KettuStrings.t("No interactive content"),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
    }
}

/**
 * Quiet 7dp fox-orange breathing indicator shown beside the "Waiting" label on Style A cards.
 * Respects the Android animator duration scale so reduced-motion users see a calm static dot.
 */
@Composable
private fun GenUiWaitingPulseDot(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    val timeMsState = remember30FpsTimeMsState(active = true)

    Canvas(modifier = modifier.size(13.dp)) {
        val elapsed = timeMsState.value
        val pulse = if (elapsed > 0L) {
            val raw = quantizedPingPongPhase(elapsedMs = elapsed, halfPeriodMs = 950L)
            1f - 0.45f * FastOutSlowInEasing.transform(raw)
        } else {
            1f
        }
        val center = Offset(size.width / 2f, size.height / 2f)
        val dotRadius = 3.5.dp.toPx() // 7dp diameter
        val ringRadius = dotRadius + 2.5.dp.toPx()
        drawCircle(
            color = colors.attRing.copy(alpha = colors.attRing.alpha * pulse),
            radius = ringRadius,
            center = center,
        )
        drawCircle(
            color = colors.attDot.copy(alpha = pulse),
            radius = dotRadius * (0.9f + 0.1f * pulse),
            center = center,
        )
    }
}
