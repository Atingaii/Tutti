package cn.sparkon.tutti.ui.composer

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import android.view.WindowManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.ModelPickerProviderSelection
import cn.sparkon.tutti.app.SessionModel
import cn.sparkon.tutti.system.AppLockController
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.ConcentricLimitRings
import cn.sparkon.tutti.ui.common.ContextPie
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.LocalAppLocked
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.kettuShadow
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.newsession.shouldShowCodexSpeedUnavailableNotice
import cn.sparkon.tutti.ui.session.SessionMcpSection
import sh.kettu.kit.client.autoCompact
import sh.kettu.kit.client.context
import sh.kettu.kit.client.contextEstimates
import sh.kettu.kit.client.modelRequestsOverview
import sh.kettu.kit.client.refreshLimits
import sh.kettu.kit.model.ActiveSpeed
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.AutoCompactSettings
import sh.kettu.kit.model.CardWindow
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContextBreakdown
import sh.kettu.kit.model.ContextEstimates
import sh.kettu.kit.model.ContextList
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ModelRating
import sh.kettu.kit.model.ModelRequestsOverview
import sh.kettu.kit.model.OutputSpeed
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.PlanLimitLevel
import sh.kettu.kit.model.ProviderConnectionState
import sh.kettu.kit.model.ProviderFormat
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderModelSource
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.ProviderSwitchMode
import sh.kettu.kit.model.SessionProviderTarget
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionUsage
import sh.kettu.kit.model.cardGroups
import sh.kettu.kit.model.cardWindows
import sh.kettu.kit.model.hasTimedBasePool
import sh.kettu.kit.model.resolvePromptCacheSnapshot
import sh.kettu.kit.model.dialStops
import sh.kettu.kit.model.isStale
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.model.modelConfigSelects
import sh.kettu.kit.model.planTier
import sh.kettu.kit.model.switches
import sh.kettu.kit.model.tightest
import sh.kettu.kit.model.usesModelGroupPresentation
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

// ============================================================================
// 桌面同款 Model Picker 卡片、权限模式卡片与 SessionInfoSheet
// 1:1 复刻 iOS ModelMenu.swift / ComposerMenus.swift / ContextSheet.swift
// ============================================================================

private enum class ModelPickerLevel { Main, More, Agents }

private val FloatingMenuCardShape = RoundedCornerShape(20.dp)
private val FloatingMenuRowShape = RoundedCornerShape(12.dp)
private val FloatingMenuEnterSpring = spring<Float>(
    dampingRatio = 0.84f,
    stiffness = 560f,
)
private val ModelMenuLevelSpring = spring<IntOffset>(
    dampingRatio = Spring.DampingRatioNoBouncy,
    stiffness = 520f,
)
private val MODEL_BAR_WIDTH = 32.dp
private val MODEL_BAR_GAP = 10.dp

/**
 * Lock-aware floating rounded composer menu card matching iOS `ModelMenu` / `ModeMenu` geometry:
 * floats above the navigation bar and keyboard over a light scrim (`0.12f` light / `0.38f` dark)
 * with continuous 20dp corners, hairline border, and snappy spring anchor reveal.
 */
@Composable
private fun FloatingComposerMenuDialog(
    onDismiss: () -> Unit,
    maxCardWidth: Dp,
    cardTransformOrigin: TransformOrigin,
    onBackRequest: (() -> Boolean)? = null,
    content: @Composable (maxCardHeight: Dp, dismissAnimated: () -> Unit) -> Unit,
) {
    if (LocalAppLocked.current) {
        LaunchedEffect(Unit) { onDismiss() }
        return
    }

    val colors = Palette.colors
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val hostTopClearance = WindowInsets.statusBars
        .union(WindowInsets.displayCutout)
        .asPaddingValues()
        .calculateTopPadding()
        .coerceAtLeast(24.dp) + 12.dp
    var visible by remember { mutableStateOf(false) }
    var dismissing by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) { visible = true }

    fun dismissAnimated() {
        if (dismissing) return
        dismissing = true
        visible = false
        scope.launch {
            delay(145L)
            onDismiss()
        }
    }

    val animProgress by animateFloatAsState(
        targetValue = if (visible) 1f else 0f,
        animationSpec = if (visible) {
            FloatingMenuEnterSpring
        } else {
            tween(durationMillis = 140, easing = FastOutSlowInEasing)
        },
        label = "floatingComposerMenuReveal",
    )
    val maxScrimAlpha = if (colors.isDark) 0.38f else 0.12f

    Dialog(
        onDismissRequest = {
            if (onBackRequest?.invoke() != true) {
                dismissAnimated()
            }
        },
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        val dialogWindow = (LocalView.current.parent as? DialogWindowProvider)?.window
        SideEffect {
            dialogWindow?.let { w ->
                w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                w.setDimAmount(0f)
            }
        }

        BackHandler {
            if (onBackRequest?.invoke() != true) {
                dismissAnimated()
            }
        }

        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = (maxScrimAlpha * animProgress).coerceIn(0f, 1f)))
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                ) { dismissAnimated() }
                .padding(top = hostTopClearance)
                .navigationBarsPadding()
                .imePadding()
                .padding(horizontal = 12.dp)
                .padding(bottom = 12.dp),
            contentAlignment = Alignment.BottomCenter,
        ) {
            val maxCardHeight = (maxHeight - 16.dp).coerceAtLeast(240.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .widthIn(max = maxCardWidth)
                    .heightIn(max = maxCardHeight)
                    .graphicsLayer {
                        val p = animProgress
                        alpha = p.coerceIn(0f, 1f)
                        scaleX = 0.94f + 0.06f * p
                        scaleY = 0.94f + 0.06f * p
                        translationY = (1f - p) * with(density) { 14.dp.toPx() }
                        transformOrigin = cardTransformOrigin
                    }
                    .kettuShadow(elevation = 18.dp, shape = FloatingMenuCardShape)
                    .clip(FloatingMenuCardShape)
                    .background(colors.raised)
                    .border(0.5.dp, colors.line, FloatingMenuCardShape)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                    ) { /* Consume card-surface taps so backdrop scrim does not dismiss. */ },
            ) {
                content(maxCardHeight, ::dismissAnimated)
            }
        }
    }
}

/**
 * Floating 1:1 iOS `ModelMenu` card:
 * - Main level: top 4 recommended models (transparent at rest, press-to-preview dim + staggered
 *   blue rating-bar cascade + footer crossfade), More models drill-down, effort/service-tier
 *   segmented controls, Fast mode / Ultracode switches, and Switch agent.
 * - Sublevels (`More` & `Agents`): height-locked smooth directional slide with swipe-right and
 *   system back returning cleanly to Main.
 */
private data class GroupedPickerEntry(
    val id: String,
    val title: String,
    val rawModelId: String,
    val subtitle: String?,
    val moreSubtitle: String?,
    val provider: HostModelProvider?,
    val protocol: ProviderProtocol?,
    val providerName: String,
    val markId: String,
    val rating: ModelRating?,
    val switchMode: ProviderSwitchMode,
    val disabled: Boolean,
    val footCaption: String,
    val searchText: String,
    val officialChoice: ConfigOption.Choice?,
)

private data class GroupedPickerSection(
    val id: String,
    val title: String,
    val detail: String?,
    val warn: Boolean,
    val entries: List<GroupedPickerEntry>,
)

@Composable
fun ModelPickerSheet(
    agentId: String,
    host: HostModel,
    options: List<ConfigOption>,
    running: Boolean,
    onSetOption: (String, ConfigValue) -> Unit,
    onSwitchAgent: ((String) -> Unit)? = null,
    onDismiss: () -> Unit,
    isOnline: Boolean = true,
    loading: Boolean = false,
    footerNote: String? = null,
    activeSwitchSourceAgentId: String? = null,
    switchAgentFooterNote: String? = null,
    activeProvider: SessionProviderView? = null,
    baseProvider: SessionProviderView? = null,
    hasTurns: Boolean = false,
    onPickProvider: ((ModelPickerProviderSelection) -> Unit)? = null,
) {
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val density = LocalDensity.current
    val hostState by host.state.collectAsState()

    var level by remember { mutableStateOf(ModelPickerLevel.Main) }
    var searchQuery by remember { mutableStateOf("") }
    var footHint by remember { mutableStateOf<String?>(null) }
    var pressedModelValue by remember { mutableStateOf<String?>(null) }
    var mainHeightPx by remember { mutableIntStateOf(0) }

    val activeAgent = remember(hostState.agents, agentId) {
        hostState.agents.firstOrNull { it.id == agentId }
    }
    val modelOption = remember(options) {
        options.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    }
    val rawEffortOption = remember(options) {
        options.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
    }
    val providerCapable = remember(agentId, onPickProvider) {
        onPickProvider != null && AgentProviderRouting.supportsModelProviders(agentId)
    }
    val boundProviders = remember(providerCapable, agentId, hostState.providers, hostState.agentProviders) {
        if (!providerCapable) {
            emptyList()
        } else {
            val byId = hostState.providers.associateBy { it.id }
            val cfg = hostState.agentProviders[agentId]
            cfg?.bindings.orEmpty().mapNotNull { binding ->
                val prov = byId[binding.providerId] ?: return@mapNotNull null
                val proto = AgentProviderRouting.resolveRoute(agentId, prov, binding).upstreamProtocolOrNull
                    ?: return@mapNotNull null
                HostModel.BoundProvider(provider = prov, protocol = proto, mainModel = binding.mainModel)
            }
        }
    }
    val effectiveBaseProvider = baseProvider ?: activeProvider
    val useGroupedMenu = providerCapable && (boundProviders.isNotEmpty() || activeProvider != null || effectiveBaseProvider != null)
    val activeProviderRecord = remember(activeProvider, hostState.providers) {
        activeProvider?.let { ap -> hostState.providers.firstOrNull { it.id == ap.providerId } }
    }
    val activeProviderName = remember(activeProvider, activeProviderRecord) {
        activeProvider?.let { activeProviderRecord?.name ?: it.providerId }
    }
    val effortOption = remember(activeProvider, activeProviderRecord, agentId, hostState.agentOptions, rawEffortOption) {
        if (activeProvider == null) {
            rawEffortOption
        } else {
            val knownLevels = hostState.agentOptions.firstOrNull { it.agentId == agentId }?.levels
            AgentProviderRouting.resolveEffortOption(
                agentId = agentId,
                providerView = activeProvider,
                providerRecord = activeProviderRecord,
                knownLevels = knownLevels,
                fallbackOption = rawEffortOption,
            )
        }
    }
    val modelConfigSelects = remember(options) { options.modelConfigSelects().filterNot { it.id == "codex_context_window" } }
    val switchOptions = remember(options) { options.switches() }
    val ultracodeOn = remember(switchOptions) {
        switchOptions.any {
            it.id.contains("ultra", ignoreCase = true) && it.isBooleanOn
        }
    }

    val allChoices = modelOption?.choices.orEmpty()
    val currentModelValue = (modelOption?.value as? ConfigValue.Text)?.value
    val shownModels = remember(allChoices, currentModelValue) {
        val firstFour = allChoices.take(4)
        val chosen = allChoices.firstOrNull { it.value == currentModelValue }
        if (chosen != null && firstFour.none { it.value == chosen.value }) {
            allChoices.take(3) + chosen
        } else {
            firstFour
        }
    }
    val moreModels = remember(allChoices, shownModels) {
        val shownValues = shownModels.map { it.value }.toSet()
        allChoices.filter { it.value !in shownValues }
    }
    val activeChoice = remember(allChoices, currentModelValue) {
        allChoices.firstOrNull { it.value == currentModelValue }
    }

    val activeGroupedSelectionId = remember(activeProvider, currentModelValue) {
        if (activeProvider != null) {
            AgentProviderRouting.encodeProviderModelChoice(activeProvider.providerId, activeProvider.model)
        } else {
            currentModelValue.orEmpty()
        }
    }
    val currentProviderTarget = remember(effectiveBaseProvider, agentId, hostState.providers) {
        if (effectiveBaseProvider != null) {
            val record = hostState.providers.firstOrNull { it.id == effectiveBaseProvider.providerId }
            SessionProviderTarget.Provider(
                providerId = effectiveBaseProvider.providerId,
                protocol = AgentProviderRouting.resolveProtocol(agentId, effectiveBaseProvider, record),
                model = effectiveBaseProvider.model,
            )
        } else {
            SessionProviderTarget.Official
        }
    }
    val officialVendorDetail = remember(activeAgent, agentId) {
        activeAgent?.account?.planTier?.takeIf { it.isNotBlank() }
            ?: activeAgent?.account?.label?.takeIf { it.isNotBlank() }
            ?: when (AgentProviderRouting.harnessId(agentId)) {
                "codex" -> "OpenAI"
                "claude-code" -> "Anthropic"
                "gemini" -> "Google"
                "deepseek" -> "DeepSeek"
                else -> null
            }
    }
    val groupedSections = remember(
        useGroupedMenu,
        boundProviders,
        activeProvider,
        activeProviderRecord,
        allChoices,
        agentId,
        activeAgent,
        hasTurns,
        currentProviderTarget,
        officialVendorDetail,
        isOnline,
        running,
        modelOption?.idleOnly,
    ) {
        if (!useGroupedMenu) {
            emptyList()
        } else {
            val sections = mutableListOf<GroupedPickerSection>()
            val seenIds = HashSet<String>()
            val officialLabel = KettuStrings.t("Official")

            fun buildCustomEntry(
                provider: HostModelProvider,
                proto: ProviderProtocol,
                entry: ProviderModel,
                isUnreachable: Boolean,
                isAuthBad: Boolean,
                isDown: Boolean,
            ): GroupedPickerEntry {
                val displayName = AgentProviderRouting.displayModelName(entry.id, entry.name)
                val ctx = entry.contextWindow?.let(ProviderFormat::contextTokens)?.takeIf { it.isNotEmpty() }
                val idPart = if (displayName != entry.id) entry.id else null
                val subtitle = listOfNotNull(provider.name, idPart, ctx)
                    .joinToString(" \u00B7 ")
                    .ifBlank { null }
                val moreSub = listOfNotNull(idPart, ctx)
                    .joinToString(" \u00B7 ")
                    .ifBlank { null }
                val synthChoice = ConfigOption.Choice(value = entry.id, name = displayName)
                val rating = ModelRating.ofRow(synthChoice)
                val markId = resolveModelVendorMark(synthChoice, agentId)
                val switchMode = AgentProviderRouting.classifySwitch(
                    agentId = agentId,
                    hasTurns = hasTurns,
                    current = currentProviderTarget,
                    next = SessionProviderTarget.Provider(provider.id, proto, entry.id),
                )
                val infoLine = listOfNotNull(provider.name, ctx).joinToString(" \u00B7 ")
                val caption = when {
                    isUnreachable -> KettuStrings.tf("%@ is not running", provider.name)
                    isAuthBad -> KettuStrings.tf("Check API key for %@", provider.name)
                    switchMode is ProviderSwitchMode.Handoff -> KettuStrings.tf("Handoff \u00B7 %@", infoLine)
                    switchMode == ProviderSwitchMode.SameProtocol -> KettuStrings.tf("Next turn \u00B7 %@", infoLine)
                    else -> infoLine.ifBlank { displayName }
                }
                val searchText = listOfNotNull(displayName, entry.id, provider.name, ctx).joinToString(" ")
                return GroupedPickerEntry(
                    id = AgentProviderRouting.encodeProviderModelChoice(provider.id, entry.id),
                    title = displayName,
                    rawModelId = entry.id,
                    subtitle = subtitle,
                    moreSubtitle = moreSub,
                    provider = provider,
                    protocol = proto,
                    providerName = provider.name,
                    markId = markId,
                    rating = rating,
                    switchMode = switchMode,
                    disabled = isDown || !isOnline,
                    footCaption = caption,
                    searchText = searchText,
                    officialChoice = null,
                )
            }

            for (bound in boundProviders) {
                val provider = bound.provider
                seenIds.add(provider.id)
                val isUnreachable = provider.status.state == ProviderConnectionState.UNREACHABLE
                val isAuthBad = provider.status.state == ProviderConnectionState.AUTH_ERROR
                val isDown = isUnreachable || isAuthBad
                val detail = when {
                    isUnreachable -> KettuStrings.t("Not running")
                    isAuthBad -> KettuStrings.t("Auth error")
                    else -> ProviderFormat.balance(provider.balance)
                }
                val enabled = provider.models.filter { it.enabled }
                val candidates = (if (enabled.isNotEmpty()) enabled else provider.models).toMutableList()
                val ensureIds = listOfNotNull(
                    activeProvider?.takeIf { it.providerId == provider.id }?.model,
                    bound.mainModel.takeIf { candidates.isEmpty() && it.isNotBlank() },
                )
                for (ensureId in ensureIds) {
                    if (candidates.none { it.id == ensureId }) {
                        candidates.add(
                            0,
                            ProviderModel(
                                id = ensureId,
                                name = null,
                                enabled = true,
                                source = ProviderModelSource.CUSTOM,
                            ),
                        )
                    }
                }
                val entries = candidates.map { entry ->
                    buildCustomEntry(provider, bound.protocol, entry, isUnreachable, isAuthBad, isDown)
                }
                if (entries.isNotEmpty()) {
                    sections.add(
                        GroupedPickerSection(
                            id = provider.id,
                            title = provider.name.uppercase(Locale.ROOT),
                            detail = detail,
                            warn = isDown,
                            entries = entries,
                        ),
                    )
                }
            }

            if (activeProvider != null && activeProvider.providerId !in seenIds) {
                val record = activeProviderRecord
                val name = record?.name ?: activeProvider.providerId
                val modelEntry = record?.models?.firstOrNull { it.id == activeProvider.model }
                    ?: ProviderModel(
                        id = activeProvider.model,
                        name = null,
                        enabled = true,
                        source = ProviderModelSource.CUSTOM,
                    )
                val proto = AgentProviderRouting.resolveProtocol(agentId, activeProvider, record)
                val fallbackProvider = record ?: HostModelProvider(
                    id = activeProvider.providerId,
                    name = name,
                    models = listOf(modelEntry),
                )
                val isUnreachable = fallbackProvider.status.state == ProviderConnectionState.UNREACHABLE
                val isAuthBad = fallbackProvider.status.state == ProviderConnectionState.AUTH_ERROR
                val entry = buildCustomEntry(
                    fallbackProvider,
                    proto,
                    modelEntry,
                    isUnreachable,
                    isAuthBad,
                    isUnreachable || isAuthBad,
                )
                sections.add(
                    0,
                    GroupedPickerSection(
                        id = activeProvider.providerId,
                        title = name.uppercase(Locale.ROOT),
                        detail = null,
                        warn = false,
                        entries = listOf(entry),
                    ),
                )
            }

            if (allChoices.isNotEmpty()) {
                val officialMode = AgentProviderRouting.classifySwitch(
                    agentId = agentId,
                    hasTurns = hasTurns,
                    current = currentProviderTarget,
                    next = SessionProviderTarget.Official,
                )
                val officialLocked = !isOnline || (modelOption?.idleOnly == true && running)
                val agentDisplayName = activeAgent?.name ?: agentId
                val entries = allChoices.map { choice ->
                    val (shortName, line) = splitModelChoice(choice)
                    val targetName = officialVendorDetail ?: officialLabel
                    val caption = when (officialMode) {
                        is ProviderSwitchMode.Handoff -> KettuStrings.tf("Handoff \u00B7 %@", targetName)
                        ProviderSwitchMode.SameProtocol -> KettuStrings.tf("Next turn \u00B7 %@", targetName)
                        ProviderSwitchMode.InPlace -> line ?: choice.name
                    }
                    val searchText = listOfNotNull(
                        shortName,
                        choice.name,
                        choice.value,
                        choice.modelId,
                        officialLabel,
                        officialVendorDetail,
                        agentDisplayName,
                    ).joinToString(" ")
                    GroupedPickerEntry(
                        id = choice.value,
                        title = shortName,
                        rawModelId = choice.modelId ?: choice.value,
                        subtitle = line,
                        moreSubtitle = line,
                        provider = null,
                        protocol = null,
                        providerName = officialLabel,
                        markId = resolveModelVendorMark(choice, agentId),
                        rating = ModelRating.ofRow(choice),
                        switchMode = officialMode,
                        disabled = officialLocked,
                        footCaption = caption,
                        searchText = searchText,
                        officialChoice = choice,
                    )
                }
                sections.add(
                    GroupedPickerSection(
                        id = "__official__",
                        title = officialLabel.uppercase(Locale.ROOT),
                        detail = officialVendorDetail,
                        warn = false,
                        entries = entries,
                    ),
                )
            }

            sections
        }
    }
    val mainGroupedEntries = remember(groupedSections, activeProvider, activeGroupedSelectionId) {
        if (groupedSections.isEmpty()) {
            emptyList()
        } else {
            val sourceEntries = if (activeProvider != null) {
                groupedSections.firstOrNull { it.id == activeProvider.providerId }?.entries
            } else {
                groupedSections.firstOrNull { it.id == "__official__" }?.entries?.takeIf { it.isNotEmpty() }
            } ?: groupedSections.first().entries
            val firstFour = sourceEntries.take(4)
            val chosen = sourceEntries.firstOrNull { it.id == activeGroupedSelectionId }
            if (chosen != null && firstFour.none { it.id == chosen.id }) {
                sourceEntries.take(3) + chosen
            } else {
                firstFour
            }
        }
    }
    val moreGroupedTotalCount = remember(groupedSections) {
        groupedSections.sumOf { it.entries.size }
    }
    val headerSubtitle = remember(activeAgent, agentId, activeProviderName) {
        val primary = activeAgent?.name?.takeIf { it.isNotBlank() } ?: agentId.substringBefore('~')
        val secondary = activeProviderName
            ?: activeAgent?.account?.planTier?.takeIf { it.isNotBlank() }
            ?: activeAgent?.account?.label?.takeIf { it.isNotBlank() }
        listOfNotNull(primary, secondary).joinToString(" \u00B7 ")
    }

    fun navigateBackToMain(): Boolean {
        if (level == ModelPickerLevel.Main) return false
        searchQuery = ""
        pressedModelValue = null
        level = ModelPickerLevel.Main
        return true
    }

    FloatingComposerMenuDialog(
        onDismiss = onDismiss,
        maxCardWidth = 440.dp,
        cardTransformOrigin = TransformOrigin(0.84f, 1f),
        onBackRequest = ::navigateBackToMain,
    ) { maxCardHeight, dismissAnimated ->
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (ultracodeOn && level == ModelPickerLevel.Main) {
                        Modifier.background(
                            Brush.verticalGradient(
                                colors = listOf(Color.Transparent, colors.ultra.copy(alpha = 0.08f)),
                            ),
                        )
                    } else {
                        Modifier
                    },
                )
                .pointerInput(level) {
                    if (level == ModelPickerLevel.Main) return@pointerInput
                    var dragged = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { dragged = 0f },
                        onHorizontalDrag = { _, dragAmount -> dragged += dragAmount },
                        onDragEnd = {
                            if (dragged > with(density) { 64.dp.toPx() }) {
                                navigateBackToMain()
                            }
                        },
                    )
                },
        ) {
            AnimatedContent(
                targetState = level,
                transitionSpec = {
                    val forward = targetState != ModelPickerLevel.Main
                    val enter = slideInHorizontally(
                        animationSpec = ModelMenuLevelSpring,
                        initialOffsetX = { if (forward) (it * 0.28f).roundToInt() else -(it * 0.28f).roundToInt() },
                    ) + fadeIn(tween(180, easing = FastOutSlowInEasing))
                    val exit = slideOutHorizontally(
                        animationSpec = ModelMenuLevelSpring,
                        targetOffsetX = { if (forward) -(it * 0.22f).roundToInt() else (it * 0.22f).roundToInt() },
                    ) + fadeOut(tween(130, easing = FastOutSlowInEasing))
                    enter togetherWith exit using SizeTransform(clip = true)
                },
                label = "modelPickerLevel",
            ) { currentLevel ->
                when (currentLevel) {
                    ModelPickerLevel.Main -> {
                        val hasAnyRating = if (useGroupedMenu) {
                            mainGroupedEntries.any { it.rating != null }
                        } else {
                            shownModels.any { ModelRating.ofRow(it) != null }
                        }
                        val modelLocked = !isOnline || (modelOption?.idleOnly == true && running)
                        val effortDial = remember(effortOption) { effortOption?.let { dialStops(it) } }
                        val effortStops = effortDial?.stops.orEmpty()
                        val hasMainModels = if (useGroupedMenu) {
                            mainGroupedEntries.isNotEmpty() || moreGroupedTotalCount > 0
                        } else {
                            shownModels.isNotEmpty()
                        }
                        val hasControls = hasMainModels ||
                            effortStops.isNotEmpty() ||
                            modelConfigSelects.isNotEmpty() ||
                            switchOptions.isNotEmpty() ||
                            onSwitchAgent != null
                        val litModelValue = pressedModelValue ?: if (useGroupedMenu) activeGroupedSelectionId else currentModelValue
                        val litChoice = shownModels.firstOrNull { it.value == litModelValue } ?: activeChoice
                        val litGrouped = mainGroupedEntries.firstOrNull { it.id == litModelValue }
                            ?: mainGroupedEntries.firstOrNull { it.id == activeGroupedSelectionId }

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .onSizeChanged { sz ->
                                    if (sz.height > 0) mainHeightPx = sz.height
                                }
                                .verticalScroll(rememberScrollState())
                                .padding(6.dp),
                        ) {
                            if (useGroupedMenu && headerSubtitle.isNotBlank()) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 6.dp),
                                    verticalArrangement = Arrangement.spacedBy(1.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("Model"),
                                        style = KettuType.rowTitle.copy(
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        ),
                                        color = colors.ink,
                                        maxLines = 1,
                                    )
                                    Text(
                                        text = headerSubtitle,
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }

                            if (!hasControls) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 20.dp, vertical = 28.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    if (loading && isOnline) {
                                        DotMatrix(
                                            size = 18.dp,
                                            color = colors.control,
                                        )
                                        Text(
                                            text = KettuStrings.t("Loading models…"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            textAlign = TextAlign.Center,
                                        )
                                    } else {
                                        Text(
                                            text = if (!isOnline) {
                                                KettuStrings.t("Computer is offline")
                                            } else {
                                                KettuStrings.t("No selectable models are available yet.")
                                            },
                                            style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                            color = colors.ink,
                                            textAlign = TextAlign.Center,
                                        )
                                        if (!isOnline) {
                                            Text(
                                                text = KettuStrings.t("Reconnect to switch models."),
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                                textAlign = TextAlign.Center,
                                            )
                                        }
                                    }
                                }
                            }

                            // Model table header and top 4 models (grouped provider mode or official-only mode)
                            if (useGroupedMenu) {
                                if (mainGroupedEntries.isNotEmpty()) {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .height(26.dp)
                                            .padding(horizontal = 12.dp)
                                            .padding(top = 2.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            text = if (headerSubtitle.isBlank()) KettuStrings.t("Model") else "",
                                            style = KettuType.tag.copy(
                                                fontSize = 11.sp,
                                                fontWeight = FontWeight.Medium,
                                            ),
                                            color = colors.faint,
                                            maxLines = 1,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (hasAnyRating) {
                                            Row(horizontalArrangement = Arrangement.spacedBy(MODEL_BAR_GAP)) {
                                                MetricHeaderLabel(KettuStrings.t("Speed"))
                                                MetricHeaderLabel(KettuStrings.t("Quality"))
                                                MetricHeaderLabel(KettuStrings.t("Cost"))
                                            }
                                        }
                                    }

                                    mainGroupedEntries.forEach { entry ->
                                        val chosen = activeGroupedSelectionId == entry.id
                                        val isLit = litModelValue == entry.id
                                        GroupedMainModelRow(
                                            entry = entry,
                                            chosen = chosen,
                                            lit = isLit,
                                            dimmed = pressedModelValue != null && pressedModelValue != entry.id,
                                            rated = hasAnyRating,
                                            onPressedChange = { down ->
                                                pressedModelValue = if (down) {
                                                    entry.id
                                                } else if (pressedModelValue == entry.id) {
                                                    null
                                                } else {
                                                    pressedModelValue
                                                }
                                            },
                                            onClick = {
                                                if (!isOnline) {
                                                    footHint = KettuStrings.t("Computer is offline")
                                                } else if (entry.disabled) {
                                                    footHint = entry.footCaption
                                                } else {
                                                    haptics.segmentTick()
                                                    onPickProvider?.invoke(
                                                        ModelPickerProviderSelection(
                                                            provider = entry.provider,
                                                            protocol = entry.protocol,
                                                            modelId = entry.officialChoice?.value ?: entry.rawModelId,
                                                            modelName = entry.title,
                                                        ),
                                                    )
                                                    dismissAnimated()
                                                }
                                            },
                                        )
                                    }
                                }
                                if (moreGroupedTotalCount > 0) {
                                    val moreInteraction = remember { MutableInteractionSource() }
                                    val morePressed by moreInteraction.collectIsPressedAsState()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 40.dp)
                                            .clip(FloatingMenuRowShape)
                                            .background(if (morePressed) colors.selected else Color.Transparent)
                                            .clickable(
                                                interactionSource = moreInteraction,
                                                indication = null,
                                            ) {
                                                haptics.segmentTick()
                                                searchQuery = ""
                                                footHint = null
                                                pressedModelValue = null
                                                level = ModelPickerLevel.More
                                            }
                                            .padding(horizontal = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = KettuStrings.t("More models"),
                                            style = KettuType.body.copy(fontSize = 15.sp),
                                            color = colors.ink2,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(
                                            text = moreGroupedTotalCount.toString(),
                                            style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                                            color = colors.faint,
                                        )
                                        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                                    }
                                }
                            } else if (modelOption != null && shownModels.isNotEmpty()) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(26.dp)
                                        .padding(horizontal = 12.dp)
                                        .padding(top = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = KettuStrings.t("Model"),
                                        style = KettuType.tag.copy(
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Medium,
                                        ),
                                        color = colors.faint,
                                        maxLines = 1,
                                        modifier = Modifier.weight(1f),
                                    )
                                    if (hasAnyRating) {
                                        Row(horizontalArrangement = Arrangement.spacedBy(MODEL_BAR_GAP)) {
                                            MetricHeaderLabel(KettuStrings.t("Speed"))
                                            MetricHeaderLabel(KettuStrings.t("Quality"))
                                            MetricHeaderLabel(KettuStrings.t("Cost"))
                                        }
                                    }
                                }

                                // Top 4 recommended models
                                shownModels.forEach { choice ->
                                    val chosen = currentModelValue == choice.value
                                    val isLit = litModelValue == choice.value
                                    DesktopModelRow(
                                        agentId = agentId,
                                        choice = choice,
                                        chosen = chosen,
                                        lit = isLit,
                                        dimmed = pressedModelValue != null && pressedModelValue != choice.value,
                                        rated = hasAnyRating,
                                        locked = modelLocked,
                                        onPressedChange = { down ->
                                            pressedModelValue = if (down) {
                                                choice.value
                                            } else if (pressedModelValue == choice.value) {
                                                null
                                            } else {
                                                pressedModelValue
                                            }
                                        },
                                        onClick = {
                                            if (!isOnline) {
                                                footHint = KettuStrings.t("Computer is offline")
                                            } else if (modelLocked) {
                                                footHint = KettuStrings.t("Changes between turns")
                                            } else {
                                                haptics.segmentTick()
                                                onSetOption(modelOption.id, ConfigValue.Text(choice.value))
                                                dismissAnimated()
                                            }
                                        },
                                    )
                                }

                                // More models drill-down entry
                                if (moreModels.isNotEmpty()) {
                                    val moreInteraction = remember { MutableInteractionSource() }
                                    val morePressed by moreInteraction.collectIsPressedAsState()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 40.dp)
                                            .clip(FloatingMenuRowShape)
                                            .background(if (morePressed) colors.selected else Color.Transparent)
                                            .clickable(
                                                interactionSource = moreInteraction,
                                                indication = null,
                                            ) {
                                                haptics.segmentTick()
                                                searchQuery = ""
                                                footHint = null
                                                pressedModelValue = null
                                                level = ModelPickerLevel.More
                                            }
                                            .padding(horizontal = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = KettuStrings.t("More models"),
                                            style = KettuType.body.copy(fontSize = 15.sp),
                                            color = colors.ink2,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(
                                            text = moreModels.size.toString(),
                                            style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                                            color = colors.faint,
                                        )
                                        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                                    }
                                }
                            }

                            // Effort, model-config selects (e.g. Speed tiers), switches, and Switch agent
                            val showCodexSpeedNotice = shouldShowCodexSpeedUnavailableNotice(
                                agentId = agentId,
                                options = options,
                                isOnline = isOnline,
                                loadingOptions = loading,
                            )
                            val hasSettingsSection = effortStops.isNotEmpty() ||
                                modelConfigSelects.isNotEmpty() ||
                                switchOptions.isNotEmpty() ||
                                showCodexSpeedNotice ||
                                onSwitchAgent != null
                            if (hasMainModels && hasSettingsSection) {
                                HorizontalDivider(
                                    color = colors.lineSubtle,
                                    thickness = 0.5.dp,
                                    modifier = Modifier.padding(vertical = 4.dp),
                                )
                            }

                            // Effort segmented control with normalized stop labels
                            if (effortOption != null && effortStops.isNotEmpty()) {
                                val effortLocked = !isOnline || (effortOption.idleOnly == true && running)
                                val effortSelected = effortDial?.shown.orEmpty()
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .alpha(if (effortLocked) 0.45f else 1f)
                                        .padding(horizontal = 12.dp)
                                        .padding(top = 8.dp, bottom = 6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        text = effortOption.name,
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                                        color = colors.ink3,
                                    )
                                    KettuSegmentedControl(
                                        options = effortStops.map { it.value to it.name },
                                        selected = effortSelected,
                                        onSelect = { nextVal ->
                                            if (!isOnline) {
                                                footHint = KettuStrings.t("Computer is offline")
                                            } else if (effortLocked) {
                                                footHint = KettuStrings.t("Changes between turns")
                                            } else {
                                                footHint = KettuStrings.t("Higher thinks longer, uses more of your plan")
                                                haptics.segmentTick()
                                                onSetOption(effortOption.id, ConfigValue.Text(nextVal))
                                            }
                                        },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                            }

                            // Model-configuration segmented selects (e.g. Codex service-tier: Standard / Fast / Ultrafast)
                            modelConfigSelects.forEach { selectOpt ->
                                val choices = selectOpt.choices.orEmpty()
                                if (choices.isEmpty()) return@forEach
                                val locked = !isOnline || (selectOpt.idleOnly == true && running)
                                val selectedValue = selectOpt.stringValue.orEmpty()
                                val currentChoice = selectOpt.activeChoice
                                val choiceHint = currentChoice?.description?.takeIf { it.isNotBlank() }
                                val lockedMessage = if (!isOnline) {
                                    KettuStrings.t("Computer is offline")
                                } else {
                                    KettuStrings.t("Changes between turns")
                                }
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .alpha(if (locked) 0.45f else 1f)
                                        .padding(horizontal = 12.dp)
                                        .padding(top = 8.dp, bottom = 6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = selectOpt.name,
                                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                                            color = colors.ink3,
                                            maxLines = 1,
                                        )
                                        if (choiceHint != null) {
                                            Text(
                                                text = choiceHint,
                                                style = KettuType.tag.copy(
                                                    fontSize = 11.5.sp,
                                                    fontWeight = FontWeight.Normal,
                                                ),
                                                color = colors.faint,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                textAlign = TextAlign.End,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                    }
                                    KettuSegmentedControl(
                                        options = choices.map { it.value to it.name },
                                        selected = selectedValue,
                                        onSelect = { nextVal ->
                                            val picked = choices.firstOrNull { it.value == nextVal }
                                            if (locked) {
                                                footHint = lockedMessage
                                            } else {
                                                footHint = picked?.description?.takeIf { it.isNotBlank() }
                                                    ?: selectOpt.description?.takeIf { it.isNotBlank() }
                                                    ?: picked?.name
                                                    ?: selectOpt.name
                                                if (nextVal != selectedValue) {
                                                    haptics.segmentTick()
                                                    onSetOption(selectOpt.id, ConfigValue.Text(nextVal))
                                                }
                                            }
                                        },
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .semantics {
                                                contentDescription = selectOpt.name
                                                stateDescription = buildString {
                                                    append(currentChoice?.name ?: selectedValue)
                                                    val detail = if (locked) {
                                                        lockedMessage
                                                    } else {
                                                        choiceHint ?: selectOpt.description?.takeIf { it.isNotBlank() }
                                                    }
                                                    if (!detail.isNullOrBlank()) {
                                                        append(", ")
                                                        append(detail)
                                                    }
                                                }
                                            },
                                    )
                                }
                            }

                            if (showCodexSpeedNotice) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 8.dp),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("Speed"),
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                                        color = colors.ink3,
                                    )
                                    Text(
                                        text = KettuStrings.t(
                                            "Not available for this model. Switch to a Codex model that supports speed tiers, or update Tutti on your computer.",
                                        ),
                                        style = KettuType.tag.copy(fontWeight = FontWeight.Normal),
                                        color = colors.faint,
                                    )
                                }
                            }

                            // Boolean switches such as Fast mode / Ultracode
                            switchOptions.forEach { opt ->
                                val checked = opt.isBooleanOn
                                val isUltra = opt.id.contains("ultra", ignoreCase = true)
                                val locked = !isOnline || (opt.idleOnly == true && running)
                                val icon = when {
                                    isUltra -> KettuIcon.Workflow
                                    opt.isFast -> KettuIcon.Bolt
                                    else -> KettuIcon.Sliders
                                }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 42.dp)
                                        .alpha(if (locked) 0.42f else 1f)
                                        .clip(FloatingMenuRowShape)
                                        .clickable {
                                            if (!isOnline) {
                                                footHint = KettuStrings.t("Computer is offline")
                                            } else if (locked) {
                                                footHint = KettuStrings.t("Changes between turns")
                                            } else {
                                                footHint = opt.description ?: opt.name
                                                haptics.toggle(!checked)
                                                onSetOption(opt.id, ConfigValue.Bool(!checked))
                                            }
                                        }
                                        .padding(horizontal = 12.dp, vertical = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Box(
                                        modifier = Modifier.width(20.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        KettuIconView(
                                            icon = icon,
                                            size = 17.dp,
                                            tint = if (isUltra && checked) colors.ultra else if (checked) colors.ink else colors.iconInk,
                                        )
                                    }
                                    Text(
                                        text = opt.name,
                                        style = KettuType.body.copy(
                                            fontSize = 15.sp,
                                            fontWeight = if (isUltra && checked) FontWeight.SemiBold else FontWeight.Normal,
                                        ),
                                        color = if (isUltra && checked) colors.ultra else colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuSwitch(
                                        checked = checked,
                                        enabled = !locked,
                                        onCheckedChange = { next ->
                                            footHint = opt.description ?: opt.name
                                            haptics.toggle(next)
                                            onSetOption(opt.id, ConfigValue.Bool(next))
                                        },
                                    )
                                }
                            }

                            // Switch agent entry (shown only when caller supports agent handoff)
                            if (onSwitchAgent != null) {
                                val switchLocked = !isOnline || running
                                val switchInteraction = remember { MutableInteractionSource() }
                                val switchPressed by switchInteraction.collectIsPressedAsState()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 42.dp)
                                        .alpha(if (switchLocked) 0.42f else 1f)
                                        .clip(FloatingMenuRowShape)
                                        .background(if (switchPressed) colors.selected else Color.Transparent)
                                        .clickable(
                                            interactionSource = switchInteraction,
                                            indication = null,
                                        ) {
                                            if (!isOnline) {
                                                footHint = KettuStrings.t("Computer is offline")
                                            } else if (running) {
                                                footHint = KettuStrings.t("Switch between turns")
                                            } else {
                                                haptics.segmentTick()
                                                searchQuery = ""
                                                footHint = null
                                                pressedModelValue = null
                                                level = ModelPickerLevel.Agents
                                            }
                                        }
                                        .padding(horizontal = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Box(
                                        modifier = Modifier.width(20.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        KettuIconView(icon = KettuIcon.Relay, size = 17.dp, tint = colors.iconInk)
                                    }
                                    Text(
                                        text = KettuStrings.t("Switch agent…"),
                                        style = KettuType.body.copy(fontSize = 15.sp),
                                        color = colors.ink,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                                }
                            }

                            // Smooth crossfading footer hint line matching iOS ModelMenu.foot
                            val defaultFooter = if (useGroupedMenu) {
                                litGrouped?.footCaption
                            } else {
                                litChoice?.let { splitModelChoice(it).second ?: it.name }
                            }
                            val footerLine = footHint
                                ?: if (!isOnline && hasControls) KettuStrings.t("Reconnect to switch models.") else null
                                ?: footerNote
                                ?: defaultFooter
                                ?: ""
                            if (footerLine.isNotBlank()) {
                                ModelMenuFooterLine(text = footerLine)
                            }
                        }
                    }

                    ModelPickerLevel.More -> {
                        val lockedHeight = with(density) {
                            maxOf(mainHeightPx.toDp(), 360.dp).coerceAtMost(maxCardHeight)
                        }
                        val sourceLabel = remember(activeAgent, agentId) {
                            listOfNotNull(
                                activeAgent?.name?.takeIf { it.isNotBlank() },
                                activeAgent?.version?.takeIf { it.isNotBlank() },
                            ).joinToString(" ").ifBlank { agentId.substringBefore("~") }
                        }

                        if (useGroupedMenu) {
                            val trimmedQuery = searchQuery.trim()
                            val filteredSections = remember(groupedSections, trimmedQuery) {
                                if (trimmedQuery.isEmpty()) {
                                    groupedSections
                                } else {
                                    groupedSections.mapNotNull { section ->
                                        val matches = section.entries.filter {
                                            it.searchText.contains(trimmedQuery, ignoreCase = true)
                                        }
                                        if (matches.isEmpty()) null else section.copy(entries = matches)
                                    }
                                }
                            }
                            val shownCount = remember(filteredSections) {
                                filteredSections.sumOf { it.entries.size }
                            }

                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(lockedHeight)
                                    .padding(6.dp),
                            ) {
                                PickerSubLevelHeader(
                                    title = KettuStrings.t("More models"),
                                    trailing = if (trimmedQuery.isEmpty()) {
                                        moreGroupedTotalCount.toString()
                                    } else {
                                        "$shownCount / $moreGroupedTotalCount"
                                    },
                                    onBack = { navigateBackToMain() },
                                )
                                PickerSearchField(
                                    value = searchQuery,
                                    onValueChange = { searchQuery = it },
                                    placeholder = KettuStrings.t("Search models"),
                                )
                                Spacer(Modifier.height(4.dp))
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .weight(1f)
                                        .verticalScroll(rememberScrollState()),
                                ) {
                                    if (filteredSections.isEmpty()) {
                                        Text(
                                            text = KettuStrings.t("No models match"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            textAlign = TextAlign.Center,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(vertical = 24.dp),
                                        )
                                    } else {
                                        filteredSections.forEach { section ->
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 4.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Text(
                                                    text = section.title,
                                                    style = KettuType.tag.copy(
                                                        fontSize = 11.sp,
                                                        fontWeight = FontWeight.Medium,
                                                    ),
                                                    color = colors.faint,
                                                    maxLines = 1,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                if (!section.detail.isNullOrBlank()) {
                                                    Text(
                                                        text = section.detail,
                                                        style = KettuType.tag.copy(fontSize = 11.sp),
                                                        color = if (section.warn) colors.warning else colors.faint,
                                                        maxLines = 1,
                                                    )
                                                }
                                            }
                                            section.entries.forEach { entry ->
                                                val chosen = activeGroupedSelectionId == entry.id
                                                val switchBadge = if (!chosen && hasTurns) {
                                                    when (entry.switchMode) {
                                                        ProviderSwitchMode.SameProtocol -> KettuStrings.t("Next turn")
                                                        is ProviderSwitchMode.Handoff -> KettuStrings.t("Handoff")
                                                        ProviderSwitchMode.InPlace -> null
                                                    }
                                                } else {
                                                    null
                                                }
                                                val rowInteraction = remember { MutableInteractionSource() }
                                                val rowPressed by rowInteraction.collectIsPressedAsState()
                                                Row(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .heightIn(min = 42.dp)
                                                        .alpha(if (entry.disabled) 0.45f else 1f)
                                                        .clip(FloatingMenuRowShape)
                                                        .background(
                                                            if (chosen || rowPressed) colors.selected else Color.Transparent,
                                                        )
                                                        .clickable(
                                                            enabled = !entry.disabled,
                                                            interactionSource = rowInteraction,
                                                            indication = null,
                                                        ) {
                                                            haptics.segmentTick()
                                                            onPickProvider?.invoke(
                                                                ModelPickerProviderSelection(
                                                                    provider = entry.provider,
                                                                    protocol = entry.protocol,
                                                                    modelId = entry.officialChoice?.value ?: entry.rawModelId,
                                                                    modelName = entry.title,
                                                                ),
                                                            )
                                                            dismissAnimated()
                                                        }
                                                        .padding(horizontal = 12.dp, vertical = 9.dp),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier.width(20.dp),
                                                        contentAlignment = Alignment.Center,
                                                    ) {
                                                        AgentMark(agentId = entry.markId, size = 18.dp)
                                                    }
                                                    Column(modifier = Modifier.weight(1f)) {
                                                        Text(
                                                            text = entry.title,
                                                            style = KettuType.rowTitle.copy(
                                                                fontSize = 15.sp,
                                                                fontWeight = FontWeight.Medium,
                                                            ),
                                                            color = colors.ink,
                                                            maxLines = 2,
                                                            overflow = TextOverflow.Ellipsis,
                                                        )
                                                        if (!entry.moreSubtitle.isNullOrBlank()) {
                                                            Text(
                                                                text = entry.moreSubtitle,
                                                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                                                color = colors.ink3,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                            )
                                                        }
                                                    }
                                                    if (switchBadge != null) {
                                                        Text(
                                                            text = switchBadge,
                                                            style = KettuType.tag.copy(
                                                                fontSize = 11.sp,
                                                                fontWeight = FontWeight.Medium,
                                                            ),
                                                            color = colors.ink3,
                                                            modifier = Modifier
                                                                .clip(CircleShape)
                                                                .background(colors.subtle)
                                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                                        )
                                                    }
                                                    if (chosen) {
                                                        KettuIconView(
                                                            icon = KettuIcon.Check,
                                                            size = 13.dp,
                                                            tint = colors.control,
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                ModelMenuFooterLine(text = KettuStrings.tf("From %@", sourceLabel))
                            }
                        } else {
                            val filtered = remember(allChoices, moreModels, searchQuery) {
                                val q = searchQuery.trim()
                                if (q.isEmpty()) moreModels
                                else allChoices.filter {
                                    it.name.contains(q, ignoreCase = true) ||
                                        it.value.contains(q, ignoreCase = true) ||
                                        it.group?.contains(q, ignoreCase = true) == true ||
                                        it.description?.contains(q, ignoreCase = true) == true
                                }
                            }
                            val grouped = remember(filtered) {
                                val map = LinkedHashMap<String, MutableList<ConfigOption.Choice>>()
                                filtered.forEach { ch ->
                                    val key = ch.group?.takeIf { it.isNotBlank() }
                                        ?: inferVendorGroupName(ch)
                                    map.getOrPut(key) { mutableListOf() }.add(ch)
                                }
                                map.entries.toList()
                            }
                            val moreLocked = !isOnline || (modelOption?.idleOnly == true && running)

                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(lockedHeight)
                                    .padding(6.dp),
                            ) {
                                PickerSubLevelHeader(
                                    title = KettuStrings.t("More models"),
                                    trailing = if (searchQuery.isBlank()) {
                                        moreModels.size.toString()
                                    } else {
                                        "${filtered.size} / ${allChoices.size}"
                                    },
                                    onBack = { navigateBackToMain() },
                                )
                                PickerSearchField(
                                    value = searchQuery,
                                    onValueChange = { searchQuery = it },
                                    placeholder = KettuStrings.t("Search models"),
                                )
                                Spacer(Modifier.height(4.dp))
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .weight(1f)
                                        .verticalScroll(rememberScrollState()),
                                ) {
                                    if (filtered.isEmpty()) {
                                        Text(
                                            text = KettuStrings.t("No models match"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            textAlign = TextAlign.Center,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(vertical = 24.dp),
                                        )
                                    } else {
                                        grouped.forEach { (groupName, items) ->
                                            if (grouped.size > 1 && groupName.isNotBlank()) {
                                                Text(
                                                    text = if (groupName == "Other") {
                                                        KettuStrings.t("Other")
                                                    } else {
                                                        groupName
                                                    },
                                                    style = KettuType.tag.copy(
                                                        fontSize = 11.sp,
                                                        fontWeight = FontWeight.Medium,
                                                    ),
                                                    color = colors.faint,
                                                    modifier = Modifier.padding(
                                                        start = 12.dp,
                                                        end = 12.dp,
                                                        top = 10.dp,
                                                        bottom = 4.dp,
                                                    ),
                                                )
                                            }
                                            items.forEach { choice ->
                                                val chosen = currentModelValue == choice.value
                                                val rowInteraction = remember { MutableInteractionSource() }
                                                val rowPressed by rowInteraction.collectIsPressedAsState()
                                                Row(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .heightIn(min = 42.dp)
                                                        .alpha(if (moreLocked) 0.45f else 1f)
                                                        .clip(FloatingMenuRowShape)
                                                        .background(
                                                            if (chosen || rowPressed) colors.selected else Color.Transparent,
                                                        )
                                                        .clickable(
                                                            enabled = !moreLocked,
                                                            interactionSource = rowInteraction,
                                                            indication = null,
                                                        ) {
                                                            if (modelOption != null) {
                                                                haptics.segmentTick()
                                                                onSetOption(modelOption.id, ConfigValue.Text(choice.value))
                                                                dismissAnimated()
                                                            }
                                                        }
                                                        .padding(horizontal = 12.dp, vertical = 9.dp),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier.width(20.dp),
                                                        contentAlignment = Alignment.Center,
                                                    ) {
                                                        AgentMark(
                                                            agentId = resolveModelVendorMark(choice, agentId),
                                                            size = 18.dp,
                                                        )
                                                    }
                                                    Column(modifier = Modifier.weight(1f)) {
                                                        Text(
                                                            text = choice.name,
                                                            style = KettuType.rowTitle.copy(
                                                                fontSize = 15.sp,
                                                                fontWeight = FontWeight.Medium,
                                                            ),
                                                            color = colors.ink,
                                                            maxLines = 2,
                                                            overflow = TextOverflow.Ellipsis,
                                                        )
                                                        if (!choice.description.isNullOrBlank()) {
                                                            Text(
                                                                text = choice.description!!,
                                                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                                                color = colors.ink3,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                            )
                                                        }
                                                    }
                                                    if (chosen) {
                                                        KettuIconView(
                                                            icon = KettuIcon.Check,
                                                            size = 13.dp,
                                                            tint = colors.control,
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                ModelMenuFooterLine(text = KettuStrings.tf("From %@", sourceLabel))
                            }
                        }
                    }

                    ModelPickerLevel.Agents -> {
                        val availableAgents = remember(hostState.agents) {
                            hostState.agents.menuAgents().ifEmpty { hostState.agents }
                        }
                        val filteredAgents = remember(availableAgents, searchQuery) {
                            val q = searchQuery.trim()
                            if (q.isEmpty()) availableAgents
                            else availableAgents.filter { it.name.contains(q, ignoreCase = true) }
                        }

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(6.dp),
                        ) {
                            PickerSubLevelHeader(
                                title = KettuStrings.t("Switch agent"),
                                trailing = "",
                                onBack = { navigateBackToMain() },
                            )
                            if (availableAgents.size > 7) {
                                PickerSearchField(
                                    value = searchQuery,
                                    onValueChange = { searchQuery = it },
                                    placeholder = KettuStrings.t("Search agents"),
                                )
                                Spacer(Modifier.height(4.dp))
                            }
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .weight(1f, fill = false)
                                    .verticalScroll(rememberScrollState()),
                            ) {
                                val nowMs = System.currentTimeMillis().toDouble()
                                filteredAgents.forEach { item ->
                                    val isCurrent = item.id == agentId
                                    val tightest = item.limits.tightest(nowMs)
                                    val warnTag: Pair<String, Boolean>? = when {
                                        item.signIn == "required" -> KettuStrings.t("Sign in") to false
                                        tightest != null && (tightest.reached || tightest.percent >= 100) ->
                                            KettuStrings.tf("%@ used up", tightest.limit.label) to true
                                        tightest != null && tightest.percent >= 90 ->
                                            "${tightest.limit.label} ${tightest.percent}%" to false
                                        else -> null
                                    }
                                    val agentInteraction = remember { MutableInteractionSource() }
                                    val agentPressed by agentInteraction.collectIsPressedAsState()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 44.dp)
                                            .clip(FloatingMenuRowShape)
                                            .background(
                                                if (isCurrent || agentPressed) colors.selected else Color.Transparent,
                                            )
                                            .clickable(
                                                interactionSource = agentInteraction,
                                                indication = null,
                                            ) {
                                                if (isCurrent) {
                                                    dismissAnimated()
                                                } else {
                                                    haptics.segmentTick()
                                                    onSwitchAgent?.invoke(item.id)
                                                    if (activeSwitchSourceAgentId != null && item.id == activeSwitchSourceAgentId) {
                                                        dismissAnimated()
                                                    } else {
                                                        // Transition directly to the target agent's model & effort level so
                                                        // choosing a target model before sending is effortless and obvious.
                                                        searchQuery = ""
                                                        footHint = null
                                                        pressedModelValue = null
                                                        level = ModelPickerLevel.Main
                                                    }
                                                }
                                            }
                                            .padding(horizontal = 12.dp, vertical = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier.width(20.dp),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            AgentMark(agentId = item.id, size = 20.dp)
                                        }
                                        Text(
                                            text = item.name,
                                            style = KettuType.rowTitle.copy(
                                                fontSize = 15.sp,
                                                fontWeight = FontWeight.Medium,
                                            ),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (warnTag != null) {
                                            Text(
                                                text = warnTag.first,
                                                style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                                                color = if (warnTag.second) colors.dangerStrong else colors.warning,
                                                maxLines = 1,
                                            )
                                        }
                                        if (isCurrent) {
                                            KettuIconView(icon = KettuIcon.Check, size = 13.dp, tint = colors.control)
                                        }
                                    }
                                }
                            }
                            ModelMenuFooterLine(
                                text = switchAgentFooterNote ?: KettuStrings.t("Takes over from your next message"),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ModelMenuFooterLine(text: String) {
    val colors = Palette.colors
    HorizontalDivider(
        color = colors.lineSubtle,
        thickness = 0.5.dp,
        modifier = Modifier.padding(top = 4.dp),
    )
    AnimatedContent(
        targetState = text,
        transitionSpec = {
            fadeIn(tween(180, easing = FastOutSlowInEasing)) togetherWith
                fadeOut(tween(120, easing = FastOutSlowInEasing))
        },
        label = "modelMenuFooter",
    ) { line ->
        Text(
            text = line,
            style = KettuType.facts.copy(fontSize = 12.5.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp)
                .padding(top = 9.dp, bottom = 5.dp),
        )
    }
}

@Composable
private fun MetricHeaderLabel(text: String) {
    Text(
        text = text,
        style = KettuType.tag.copy(
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
        ),
        color = Palette.colors.faint,
        maxLines = 1,
        softWrap = false,
        textAlign = TextAlign.Center,
        modifier = Modifier.width(MODEL_BAR_WIDTH),
    )
}

@Composable
private fun GroupedMainModelRow(
    entry: GroupedPickerEntry,
    chosen: Boolean,
    lit: Boolean,
    dimmed: Boolean,
    rated: Boolean,
    onPressedChange: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()

    LaunchedEffect(pressed) {
        onPressedChange(pressed)
    }

    val rowAlpha by animateFloatAsState(
        targetValue = when {
            entry.disabled -> 0.45f
            dimmed -> 0.50f
            else -> 1f
        },
        animationSpec = tween(180, easing = FastOutSlowInEasing),
        label = "groupedModelRowAlpha",
    )

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 46.dp)
            .alpha(rowAlpha)
            .clip(FloatingMenuRowShape)
            .background(if (pressed) colors.selected else Color.Transparent)
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            )
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.width(20.dp),
            contentAlignment = Alignment.Center,
        ) {
            AgentMark(agentId = entry.markId, size = 18.dp)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = entry.title,
                    style = KettuType.rowTitle.copy(
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (chosen) {
                    KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = colors.control)
                }
            }
            if (!entry.subtitle.isNullOrBlank()) {
                Text(
                    text = entry.subtitle,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (entry.rating != null) {
            ModelRatingBars(rating = entry.rating, lit = lit)
        } else if (rated && entry.provider == null) {
            Text(
                text = KettuStrings.t("Varies"),
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.faint,
                textAlign = TextAlign.Center,
                modifier = Modifier.width(MODEL_BAR_WIDTH * 3 + MODEL_BAR_GAP * 2),
            )
        }
    }
}

@Composable
private fun DesktopModelRow(
    agentId: String,
    choice: ConfigOption.Choice,
    chosen: Boolean,
    lit: Boolean,
    dimmed: Boolean,
    rated: Boolean,
    locked: Boolean,
    onPressedChange: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val rating = remember(choice) { ModelRating.ofRow(choice) }
    val (shortName, subtitle) = remember(choice) { splitModelChoice(choice) }
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()

    LaunchedEffect(pressed) {
        onPressedChange(pressed)
    }

    val rowAlpha by animateFloatAsState(
        targetValue = when {
            locked -> 0.45f
            dimmed -> 0.50f
            else -> 1f
        },
        animationSpec = tween(180, easing = FastOutSlowInEasing),
        label = "modelRowAlpha",
    )

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 46.dp)
            .alpha(rowAlpha)
            .clip(FloatingMenuRowShape)
            .background(if (pressed) colors.selected else Color.Transparent)
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            )
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.width(20.dp),
            contentAlignment = Alignment.Center,
        ) {
            AgentMark(agentId = resolveModelVendorMark(choice, agentId), size = 18.dp)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = shortName,
                    style = KettuType.rowTitle.copy(
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (chosen) {
                    KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = colors.control)
                }
            }
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (rating != null) {
            ModelRatingBars(rating = rating, lit = lit)
        } else if (rated) {
            Text(
                text = KettuStrings.t("Varies"),
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.faint,
                textAlign = TextAlign.Center,
                modifier = Modifier.width(MODEL_BAR_WIDTH * 3 + MODEL_BAR_GAP * 2),
            )
        }
    }
}

/** Speed / Quality / Cost three-column five-segment bars with staggered blue cascade on lit row (1:1 iOS ModelMenu.Bars). */
@Composable
fun ModelRatingBars(
    rating: ModelRating,
    lit: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val activeDefault = if (colors.isDark) Color.White.copy(alpha = 0.26f) else Color.Black.copy(alpha = 0.20f)
    val inactiveTrack = if (colors.isDark) Color.White.copy(alpha = 0.09f) else Color.Black.copy(alpha = 0.07f)
    val litAccent = colors.control.copy(alpha = 0.80f)

    Row(
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(MODEL_BAR_GAP),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        listOf(rating.speed, rating.quality, rating.cost).forEachIndexed { column, level ->
            Row(
                modifier = Modifier.width(MODEL_BAR_WIDTH),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                for (step in 0 until 5) {
                    val filled = step < level
                    val segColor by animateColorAsState(
                        targetValue = when {
                            !filled -> inactiveTrack
                            lit -> litAccent
                            else -> activeDefault
                        },
                        animationSpec = tween(
                            durationMillis = 180,
                            delayMillis = if (lit && filled) column * 65 + step * 40 else 0,
                            easing = FastOutSlowInEasing,
                        ),
                        label = "ratingSeg_${column}_$step",
                    )
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(4.dp)
                            .clip(RoundedCornerShape(1.dp))
                            .background(segColor),
                    )
                }
            }
        }
    }
}

@Composable
private fun PickerSubLevelHeader(
    title: String,
    trailing: String,
    onBack: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 42.dp)
            .clip(FloatingMenuRowShape)
            .clickable(onClick = onBack)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.width(20.dp),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.ChevronLeft, size = 16.dp, tint = colors.ink3)
        }
        Text(
            text = title,
            style = KettuType.rowTitle.copy(
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
            ),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (trailing.isNotBlank()) {
            Text(
                text = trailing,
                style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                color = colors.faint,
            )
        }
    }
}

@Composable
private fun PickerSearchField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp)
            .padding(bottom = 4.dp)
            .height(36.dp)
            .clip(shape)
            .background(colors.hover)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty()) {
                Text(placeholder, style = KettuType.body.copy(fontSize = 15.sp), color = colors.faint)
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (value.isNotEmpty()) {
            KettuIconView(
                icon = KettuIcon.XCircle,
                size = 15.dp,
                tint = colors.faint,
                modifier = Modifier.clickable { onValueChange("") },
            )
        }
    }
}

// ============================================================================
// PermissionModeSheet: Floating 1:1 iOS ModeMenu card
// ============================================================================

@Composable
fun PermissionModeSheet(
    option: ConfigOption,
    running: Boolean,
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit,
    isAllowed: ((String) -> Boolean)? = null,
    footerNote: String? = null,
    footerActionLabel: String? = null,
    onFooterAction: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val choices = option.choices.orEmpty()
    val currentVal = (option.value as? ConfigValue.Text)?.value
    val plainChoices = remember(choices) { choices.filterNot { isFullAccessMode(it.value, it.name) } }
    val dangerChoices = remember(choices) { choices.filter { isFullAccessMode(it.value, it.name) } }
    val locked = option.idleOnly == true && running

    FloatingComposerMenuDialog(
        onDismiss = onDismiss,
        maxCardWidth = 340.dp,
        cardTransformOrigin = TransformOrigin(0.16f, 1f),
    ) { _, dismissAnimated ->
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (locked) 0.5f else 1f)
                .verticalScroll(rememberScrollState())
                .padding(6.dp),
        ) {
            Text(
                text = KettuStrings.t("Permission mode"),
                style = KettuType.facts.copy(
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                ),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
            )
            plainChoices.forEach { ch ->
                val allowed = isAllowed?.invoke(ch.value) ?: true
                PermissionModeRow(
                    choice = ch,
                    selected = currentVal == ch.value,
                    dangerous = false,
                    enabled = !locked && allowed,
                    ceilingLocked = !allowed,
                    onClick = {
                        haptics.segmentTick()
                        onSelect(ch.value)
                        dismissAnimated()
                    },
                )
            }
            if (dangerChoices.isNotEmpty()) {
                if (plainChoices.isNotEmpty()) {
                    HorizontalDivider(
                        color = colors.lineSubtle,
                        thickness = 0.5.dp,
                        modifier = Modifier.padding(vertical = 4.dp),
                    )
                }
                dangerChoices.forEach { ch ->
                    val allowed = isAllowed?.invoke(ch.value) ?: true
                    PermissionModeRow(
                        choice = ch,
                        selected = currentVal == ch.value,
                        dangerous = true,
                        enabled = !locked && allowed,
                        ceilingLocked = !allowed,
                        onClick = {
                            haptics.reject()
                            onSelect(ch.value)
                            dismissAnimated()
                        },
                    )
                }
            }
            if (!footerNote.isNullOrBlank() || (!footerActionLabel.isNullOrBlank() && onFooterAction != null)) {
                HorizontalDivider(
                    color = colors.lineSubtle,
                    thickness = 0.5.dp,
                    modifier = Modifier.padding(vertical = 6.dp),
                )
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (!footerNote.isNullOrBlank()) {
                        Text(
                            text = footerNote,
                            style = KettuType.tag.copy(fontSize = 11.5.sp, lineHeight = 16.sp),
                            color = colors.ink3,
                        )
                    }
                    if (!footerActionLabel.isNullOrBlank() && onFooterAction != null) {
                        Text(
                            text = footerActionLabel,
                            style = KettuType.tag.copy(
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.Medium,
                            ),
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable {
                                    dismissAnimated()
                                    onFooterAction()
                                }
                                .padding(vertical = 2.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun PermissionModeRow(
    choice: ConfigOption.Choice,
    selected: Boolean,
    dangerous: Boolean,
    enabled: Boolean,
    ceilingLocked: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val fg = if (dangerous) colors.dangerStrong else colors.ink
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (ceilingLocked) 0.42f else 1f)
            .clip(FloatingMenuRowShape)
            .background(if (pressed) colors.selected else Color.Transparent)
            .clickable(
                enabled = enabled,
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            )
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .width(20.dp)
                .padding(top = 2.dp),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = permissionModeIcon(choice.value, choice.name),
                size = 17.dp,
                tint = if (dangerous) colors.dangerStrong else colors.iconInk,
            )
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = choice.name,
                style = KettuType.body.copy(
                    fontSize = 15.sp,
                    fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal,
                ),
                color = fg,
            )
            if (!choice.description.isNullOrBlank()) {
                Text(
                    text = choice.description!!,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = if (dangerous) colors.dangerStrong.copy(alpha = 0.85f) else colors.ink3,
                )
            }
        }
        if (ceilingLocked) {
            KettuIconView(
                icon = KettuIcon.Lock,
                size = 14.dp,
                tint = colors.ink3,
                modifier = Modifier.padding(top = 3.dp),
            )
        } else if (selected) {
            KettuIconView(
                icon = KettuIcon.Check,
                size = 13.dp,
                tint = colors.control,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}

// ============================================================================
// SessionInfoSheet：上下文 Token 分类进度条、输出速度、套餐限额与会话元信息
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionInfoSheet(
    sessionModel: SessionModel,
    host: HostModel,
    onNavigate: (AppRoute) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sessionState by sessionModel.state.collectAsState()
    val hostState by host.state.collectAsState()
    val planDisplayMode = host.app?.state?.collectAsState()?.value?.planLimitDisplayMode ?: PlanLimitDisplayMode.USED
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val view = sessionState.sessionView
    val summary = sessionState.summary
    val usage = sessionState.sessionUsage
    val agentId = view?.agentId ?: summary?.agentId
    val agent = remember(agentId, hostState.agents) {
        agentId?.let { id -> hostState.agents.firstOrNull { it.id == id } }
    }
    // 套餐限额分区在待切换智能体时跟随即将接手的目标智能体；上下文与缓存仍归属原会话智能体
    val limitTarget = remember(agentId, sessionState.pendingSwitchAgentId, hostState.agents) {
        resolveSessionPlanLimitTarget(
            sessionAgentId = agentId,
            pendingSwitchAgentId = sessionState.pendingSwitchAgentId,
            agents = hostState.agents,
        )
    }
    val promptCacheSnapshot = remember(view, summary, agent?.account) {
        resolvePromptCacheSnapshot(
            session = view,
            summary = summary,
            account = agent?.account,
        )
    }
    var cacheNowMs by remember(promptCacheSnapshot.expiry) {
        mutableLongStateOf(System.currentTimeMillis())
    }
    LaunchedEffect(promptCacheSnapshot.expiry) {
        val expiry = promptCacheSnapshot.expiry ?: return@LaunchedEffect
        while (true) {
            val now = System.currentTimeMillis()
            cacheNowMs = now
            val waitMs = nextPromptCacheTickDelayMs(expiry, now) ?: break
            delay(waitMs)
        }
    }
    val promptCacheInfo = remember(
        promptCacheSnapshot,
        sessionState.isRunning,
        cacheNowMs,
        KettuStrings.currentLocale,
    ) {
        buildPromptCacheInfoPresentation(
            snapshot = promptCacheSnapshot,
            running = sessionState.isRunning,
            nowMs = cacheNowMs,
        )
    }

    var breakdown by remember { mutableStateOf(sessionState.contextBreakdown) }
    var estimates by remember { mutableStateOf<ContextEstimates?>(null) }
    var autoCompact by remember { mutableStateOf<AutoCompactSettings?>(null) }
    var overview by remember { mutableStateOf<ModelRequestsOverview?>(null) }
    var openedContextList by remember { mutableStateOf<ContextList?>(null) }

    LaunchedEffect(view?.id, usage?.used, sessionState.isRunning) {
        if (view != null && host.isOnline) {
            if (!sessionState.isRunning) {
                runCatching { host.client.context(view.id) }.onSuccess { if (it != null) breakdown = it }
            }
            runCatching { host.client.contextEstimates(view.id) }.onSuccess { estimates = it }
            runCatching { host.client.autoCompact(view.agentId) }.onSuccess { autoCompact = it }
            runCatching { host.client.modelRequestsOverview(view.id) }.onSuccess { overview = it }
        }
    }

    // 打开会话信息页时刷新目标限额智能体的最新套餐限额（目标不存在或非账号限额时跳过）
    LaunchedEffect(limitTarget.agentId, host.isOnline) {
        val targetAgent = limitTarget.agent ?: return@LaunchedEffect
        if (host.isOnline && (targetAgent.limits.isNotEmpty() || targetAgent.account?.kind == "account")) {
            runCatching { host.client.refreshLimits(targetAgent.id) }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        val listDetail = openedContextList
        if (listDetail != null) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                PickerSubLevelHeader(
                    title = listDetail.name,
                    trailing = listDetail.items.size.toString(),
                    onBack = { openedContextList = null },
                )
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 380.dp)
                        .verticalScroll(rememberScrollState()),
                ) {
                    listDetail.items.forEachIndexed { idx, item ->
                        if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(item.name, style = KettuType.code, color = colors.ink, maxLines = 2)
                                if (!item.detail.isNullOrBlank()) {
                                    Text(item.detail!!, style = KettuType.facts, color = colors.ink3)
                                }
                            }
                            Text(item.tokens, style = KettuType.facts, color = colors.ink2)
                        }
                    }
                }
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 18.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                // 标题头：Agent 标志 + Session info + 模型/请求数摘要
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (view != null) {
                        AgentMark(agentId = view.agentId, size = 24.dp)
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(KettuStrings.t("Session info"), style = KettuType.navTitle, color = colors.ink)
                        val subtitle = buildList {
                            agent?.name?.let { add(it) }
                            view?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL }?.valueName?.let { add(it) }
                            overview?.requests?.let { add(KettuStrings.tf("%lld requests", it)) }
                        }.joinToString(" · ")
                        if (subtitle.isNotBlank()) {
                            Text(subtitle, style = KettuType.facts, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }

                view?.config?.firstOrNull { it.id == "codex_context_window" }?.let { option ->
                    var expanded by remember(sessionModel) { mutableStateOf(false) }
                    var confirm by remember(sessionModel) { mutableStateOf<String?>(null) }
                    val queued = (option.pending?.get("value") as? kotlinx.serialization.json.JsonPrimitive)?.content
                    val selected = queued ?: (option.value as? ConfigValue.Text)?.value
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(KettuStrings.t("Context window"), modifier = Modifier.weight(1f), style = KettuType.section, color = colors.ink)
                        Box {
                            androidx.compose.material3.TextButton(onClick = { expanded = true }) {
                                val caption = option.choices?.find { it.value == selected }?.name ?: option.valueName
                                Text((if (queued != null) KettuStrings.t("Next turn") + " · " else "") + caption + " ▾")
                            }
                            androidx.compose.material3.DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                                option.choices.orEmpty().forEach { choice ->
                                    androidx.compose.material3.DropdownMenuItem(text = { Text(choice.name) }, onClick = {
                                        expanded = false
                                        val cap = choice.value.toLongOrNull()
                                        if (choice.value != selected) {
                                            if ((usage?.used ?: 0) > 0 && (cap == null || usage!!.used >= cap * 0.85)) {
                                                confirm = choice.value
                                            } else sessionModel.setConfigOption(option.id, ConfigValue.Text(choice.value))
                                        }
                                    })
                                }
                            }
                        }
                    }
                    confirm?.let { target ->
                        androidx.compose.material3.AlertDialog(
                            onDismissRequest = { confirm = null },
                            text = { Text(KettuStrings.t("Changing the window may compact earlier messages. Continue?")) },
                            confirmButton = { androidx.compose.material3.TextButton(onClick = {
                                confirm = null
                                sessionModel.setConfigOption(option.id, ConfigValue.Text(target))
                            }) { Text(KettuStrings.t("Continue")) } },
                            dismissButton = { androidx.compose.material3.TextButton(onClick = { confirm = null }) { Text(KettuStrings.t("Cancel")) } },
                        )
                    }
                }
                // 1. Context 分区
                if (usage != null && usage.size > 0) {
                    val fraction = usage.share.toFloat()
                    val sources = remember(breakdown) {
                        breakdown?.sources?.filter { it.tokens > 0 }.orEmpty()
                    }
                    val bufferTokens = breakdown?.buffer ?: 0

                    InfoSectionBlock(
                        title = KettuStrings.t("Context"),
                        detail = "${formatCompactTokenCount(usage.used)} / ${formatCompactTokenCount(usage.size)} · ${(fraction * 100f).roundToInt()}%",
                        leading = { ContextPie(fraction = fraction, size = 15.dp) },
                    ) {
                        // 堆叠色条
                        ContextStackedBar(
                            sources = sources,
                            bufferTokens = bufferTokens,
                            used = usage.used,
                            size = usage.size,
                        )

                        if (sources.isNotEmpty()) {
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                sources.forEachIndexed { idx, cat ->
                                    val dotColor = colors.contextSources[idx % colors.contextSources.size]
                                    val subList = breakdown?.listFor(cat)
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .then(if (subList != null) Modifier.clickable { openedContextList = subList } else Modifier)
                                            .padding(vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(9.dp)
                                                .clip(RoundedCornerShape(2.5.dp))
                                                .background(dotColor),
                                        )
                                        Text(
                                            text = cat.name,
                                            style = KettuType.facts.copy(fontSize = 14.sp),
                                            color = colors.ink,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (subList != null) {
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                                        }
                                        Text(
                                            text = formatCompactTokenCount(cat.tokens),
                                            style = KettuType.facts,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = "${((cat.tokens.toDouble() / usage.size) * 100).roundToInt()}%",
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            modifier = Modifier.width(34.dp),
                                        )
                                    }
                                }
                                if (bufferTokens > 0) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth().padding(vertical = 3.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(9.dp)
                                                .clip(RoundedCornerShape(2.5.dp))
                                                .background(colors.lineStrong),
                                        )
                                        Text(
                                            text = KettuStrings.t("Autocompact buffer"),
                                            style = KettuType.facts,
                                            color = colors.ink2,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(formatCompactTokenCount(bufferTokens), style = KettuType.facts, color = colors.ink2)
                                    }
                                }
                            }
                        } else if (sessionState.isRunning) {
                            Text(
                                text = KettuStrings.t("What fills the context shows between turns."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }

                        // Skills / MCP 估算
                        val estSkills = estimates?.skills?.mapNotNull { it.tokens }?.sum() ?: 0
                        val estMcp = estimates?.mcpServers?.mapNotNull { it.tokens }?.sum() ?: 0
                        if (estSkills > 0) {
                            InfoKeyValRow(KettuStrings.t("Skills, estimated"), "~${formatCompactTokenCount(estSkills)}")
                        }
                        if (estMcp > 0) {
                            InfoKeyValRow(KettuStrings.t("MCP servers, estimated"), "~${formatCompactTokenCount(estMcp)}")
                        }

                        // Compact now 与自动压缩阈值
                        val canCompact = view?.commands?.any { it.name == "compact" } == true
                        val compactAt = autoCompact?.let { ac ->
                            val curModel = (view?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL }?.value as? ConfigValue.Text)?.value
                            val threshold = ac.models?.firstOrNull { it.model == curModel }?.value ?: ac.all
                            threshold?.let {
                                when (ac.unit) {
                                    "percent" -> KettuStrings.tf("Auto-compacts at %lld%% full", it)
                                    else -> KettuStrings.tf("Auto-compacts at %@", formatCompactTokenCount(it))
                                }
                            }
                        }
                        if (canCompact || compactAt != null) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                if (canCompact) {
                                    KettuButton(
                                        text = KettuStrings.t("Compact now"),
                                        onClick = {
                                            sessionModel.sendCommand("/compact")
                                            onDismiss()
                                        },
                                        style = KettuButtonStyle.Subtle,
                                        icon = KettuIcon.Compact,
                                        enabled = !sessionState.isRunning && host.isOnline,
                                        compact = true,
                                    )
                                }
                                if (compactAt != null) {
                                    Text(compactAt, style = KettuType.facts, color = colors.ink3)
                                }
                            }
                        }
                    }
                }

                // 2. MCP servers section (active library & project servers, held tool diffs, live Use now apply)
                SessionMcpSection(
                    sessionModel = sessionModel,
                    host = host,
                    onDismissSheet = onDismiss,
                    onNavigate = onNavigate,
                )

                // 3. Prompt cache section (hit rate, TTL status, and token breakdown)
                if (promptCacheInfo != null) {
                    PromptCacheSection(info = promptCacheInfo)
                }

                // 3. Output speed section (latest rate and recent trend bars)
                val speed = sessionState.outputSpeed
                if (speed != null) {
                    InfoSectionBlock(
                        title = KettuStrings.t("Output speed"),
                        detail = KettuStrings.t("Last 12 requests"),
                        leading = { KettuIconView(icon = KettuIcon.Speed, size = 15.dp, tint = colors.ink2) },
                    ) {
                        OutputSpeedSection(speed = speed)
                    }
                }

                // 4. Plan limits section (grouped by model pool when applicable, flat for single base-pool plans)
                val nowMs = System.currentTimeMillis().toDouble()
                val limits = limitTarget.agent?.limits.orEmpty()
                val windows = remember(limits, nowMs) { limits.cardWindows(nowMs) }
                val limitsPresentation = remember(limits, nowMs) {
                    buildSessionPlanLimitsPresentation(limits, nowMs)
                }
                if (windows.isNotEmpty()) {
                    InfoSectionBlock(
                        title = KettuStrings.t("Plan limits"),
                        detail = limitTarget.detailLabel,
                        leading = {
                            ConcentricLimitRings(
                                ratios = windows.map { it.percent / 100f },
                                size = 16.dp,
                                strokeWidth = 2.dp,
                                showRemaining = planDisplayMode.showsRemaining,
                            )
                        },
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .clickable {
                                    onDismiss()
                                    onNavigate(AppRoute.Usage(host.id))
                                },
                        ) {
                            when (limitsPresentation) {
                                is SessionPlanLimitsPresentation.Flat -> {
                                    limitsPresentation.rows.forEachIndexed { idx, row ->
                                        if (idx > 0) {
                                            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                                        }
                                        SessionPlanLimitWindowRow(
                                            row = row,
                                            nowMs = nowMs,
                                            displayMode = planDisplayMode,
                                        )
                                    }
                                }
                                is SessionPlanLimitsPresentation.Grouped -> {
                                    limitsPresentation.sections.forEachIndexed { groupIdx, section ->
                                        if (groupIdx > 0) {
                                            HorizontalDivider(
                                                color = colors.line,
                                                thickness = 0.5.dp,
                                                modifier = Modifier.padding(vertical = 4.dp),
                                            )
                                        }
                                        if (!section.title.isNullOrBlank()) {
                                            Text(
                                                text = section.title,
                                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                                color = colors.ink2,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.padding(
                                                    top = if (groupIdx == 0) 2.dp else 4.dp,
                                                    bottom = 2.dp,
                                                ),
                                            )
                                        }
                                        section.rows.forEachIndexed { rowIdx, row ->
                                            if (rowIdx > 0) {
                                                HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                                            }
                                            SessionPlanLimitWindowRow(
                                                row = row,
                                                nowMs = nowMs,
                                                displayMode = planDisplayMode,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 4. This session 会话 Token 汇总与元信息
                if (usage?.tokens != null) {
                    val t = usage.tokens!!
                    val totalIn = t.input + (t.cacheRead ?: 0L) + (t.cacheWrite ?: 0L)
                    val costLabel = when {
                        usage.cost != null && agent?.account?.planTier == null ->
                            String.format(Locale.US, "$%.3f", usage.cost!!.amount)
                        overview?.costUsd != null ->
                            String.format(Locale.US, "$%.3f", overview!!.costUsd!!)
                        else -> ""
                    }
                    InfoSectionBlock(
                        title = KettuStrings.t("This session"),
                        detail = costLabel,
                        leading = { KettuIconView(icon = KettuIcon.Info, size = 15.dp, tint = colors.ink2) },
                    ) {
                        val parts = buildList {
                            add(KettuStrings.tf("%@ in", formatCompactTokenCount(totalIn)))
                            if ((t.cacheRead ?: 0L) > 0L) {
                                add(KettuStrings.tf("%@ cached", formatCompactTokenCount(t.cacheRead!!)))
                            }
                            add(KettuStrings.tf("%@ out", formatCompactTokenCount(t.output)))
                        }
                        Text(parts.joinToString(" · "), style = KettuType.facts, color = colors.ink2)
                        if (view != null) {
                            InfoKeyValRow(KettuStrings.t("Session ID"), view.id.take(12))
                            val projectPath = formatSessionInfoProjectPath(view.projectPath)
                            if (projectPath.isNotEmpty()) {
                                InfoKeyValRow(
                                    label = KettuStrings.t("Project"),
                                    value = projectPath,
                                    stacked = true,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun InfoSectionBlock(
    title: String,
    detail: String,
    leading: @Composable () -> Unit,
    detailColor: Color = Color.Unspecified,
    content: @Composable () -> Unit,
) {
    val colors = Palette.colors
    val resolvedDetailColor = if (detailColor == Color.Unspecified) colors.ink3 else detailColor
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            leading()
            Text(title, style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink, modifier = Modifier.weight(1f))
            if (detail.isNotBlank()) {
                Text(
                    text = detail,
                    style = KettuType.facts,
                    color = resolvedDetailColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        content()
    }
}

@Composable
private fun PromptCacheSection(info: PromptCacheInfoPresentation) {
    val colors = Palette.colors
    val isWarning = info.detailTone == PromptCacheTone.WARNING
    val headerIcon = when (info.iconKind) {
        PromptCacheIconKind.TIMER -> KettuIcon.Timer
        PromptCacheIconKind.DATABASE -> KettuIcon.Database
    }
    InfoSectionBlock(
        title = KettuStrings.t("Prompt cache"),
        detail = info.detail,
        detailColor = if (isWarning) colors.warning else colors.ink3,
        leading = {
            KettuIconView(
                icon = headerIcon,
                size = 15.dp,
                tint = if (isWarning) colors.warning else colors.ink2,
            )
        },
    ) {
        PromptCacheProgressBar(
            share = info.progressShare,
            tone = info.progressTone,
        )
        val statusSummary = info.statusSummary
        if (!statusSummary.isNullOrBlank()) {
            Text(
                text = statusSummary,
                style = KettuType.facts,
                color = if (isWarning) colors.warning else colors.ink2,
            )
        }
        val dropNotice = info.dropNotice
        if (dropNotice != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.warningTint)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Alert,
                    size = 14.dp,
                    tint = colors.warning,
                    modifier = Modifier.padding(top = 2.dp),
                )
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = dropNotice.title,
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.warning,
                        )
                        Text(
                            text = dropNotice.detail,
                            style = KettuType.tag,
                            color = colors.ink2,
                        )
                    }
                }
            }
        }
        if (info.rows.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                info.rows.forEach { row ->
                    InfoKeyValRow(label = row.label, value = row.value)
                }
            }
        }
        val footnote = info.footnote
        if (!footnote.isNullOrBlank()) {
            Text(
                text = footnote,
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
    }
}

@Composable
private fun PromptCacheProgressBar(
    share: Float,
    tone: PromptCacheTone,
) {
    val colors = Palette.colors
    val clamped = share.coerceIn(0f, 1f)
    val fillColor = if (tone == PromptCacheTone.WARNING) colors.limitWarn else colors.control
    Canvas(
        modifier = Modifier
            .fillMaxWidth()
            .height(6.dp)
            .clip(CircleShape)
            .background(colors.selected),
    ) {
        if (clamped <= 0f) return@Canvas
        drawRect(
            color = fillColor,
            topLeft = Offset.Zero,
            size = androidx.compose.ui.geometry.Size(size.width * clamped, size.height),
        )
    }
}

@Composable
private fun ContextStackedBar(
    sources: List<ContextBreakdown.Category>,
    bufferTokens: Int,
    used: Int,
    size: Int,
) {
    val colors = Palette.colors
    Canvas(
        modifier = Modifier
            .fillMaxWidth()
            .height(9.dp)
            .clip(CircleShape)
            .background(colors.selected),
    ) {
        if (size <= 0) return@Canvas
        val w = this.size.width
        val h = this.size.height
        var x = 0f
        if (sources.isNotEmpty()) {
            sources.forEachIndexed { idx, cat ->
                val segW = max(2f, w * (cat.tokens.toFloat() / size.toFloat()))
                drawRect(
                    color = colors.contextSources[idx % colors.contextSources.size],
                    topLeft = Offset(x, 0f),
                    size = androidx.compose.ui.geometry.Size(segW.coerceAtMost(w - x), h),
                )
                x += segW + 1.5f
            }
            if (bufferTokens > 0 && x < w) {
                val segW = max(2f, w * (bufferTokens.toFloat() / size.toFloat()))
                drawRect(
                    color = colors.lineStrong,
                    topLeft = Offset(x, 0f),
                    size = androidx.compose.ui.geometry.Size(segW.coerceAtMost(w - x), h),
                )
            }
        } else {
            val frac = (used.toFloat() / size.toFloat()).coerceIn(0f, 1f)
            val fill = when {
                frac >= 0.95f -> colors.usageRed
                frac >= 0.80f -> colors.usageOrange
                frac >= 0.50f -> colors.usageBlue
                else -> colors.usageGreen
            }
            drawRect(
                color = fill,
                topLeft = Offset.Zero,
                size = androidx.compose.ui.geometry.Size(w * frac, h),
            )
        }
    }
}

@Composable
private fun OutputSpeedSection(speed: OutputSpeed) {
    val colors = Palette.colors
    val lastRate = if (speed.last.ms > 0.0) speed.last.tokens * 1000.0 / speed.last.ms else 0.0
    val topRate = max(1.0, speed.recent.maxOfOrNull { it.rate } ?: 1.0)

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Column {
                Row(
                    verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = "${if (speed.last.approx) "~" else ""}${lastRate.roundToInt()}",
                        style = KettuType.hello,
                        color = colors.ink,
                    )
                    Text(
                        text = "tok/s",
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(bottom = 4.dp),
                    )
                }
                Text(
                    text = KettuStrings.tf(
                        "%@ tokens in %@ s",
                        formatCompactTokenCount(speed.last.tokens),
                        String.format(Locale.US, "%.1f", speed.last.ms / 1000.0),
                    ),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }

            // 最近 12 次速率趋势柱状图
            Row(
                modifier = Modifier.height(28.dp),
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                speed.recent.takeLast(12).forEachIndexed { idx, reading ->
                    val isNewest = idx == speed.recent.takeLast(12).lastIndex
                    val barH: Dp = max(3f, (26.0 * reading.rate / topRate).toFloat()).dp
                    Box(
                        modifier = Modifier
                            .width(7.dp)
                            .height(barH)
                            .clip(RoundedCornerShape(1.5.dp))
                            .background(if (isNewest) colors.ink else colors.lineStrong),
                    )
                }
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            if (speed.last.firstTokenMs != null) {
                SpeedStatCell(
                    value = String.format(Locale.US, "%.1f s", speed.last.firstTokenMs!! / 1000.0),
                    label = KettuStrings.t("First token"),
                )
            }
            SpeedStatCell(
                value = "${if (speed.turn.approx > 0) "~" else ""}${speed.turn.rate.roundToInt()} tok/s",
                label = KettuStrings.t("This turn"),
            )
            SpeedStatCell(
                value = "${if (speed.session.approx > 0) "~" else ""}${speed.session.rate.roundToInt()} tok/s",
                label = KettuStrings.t("This session"),
            )
        }
    }
}

@Composable
private fun SpeedStatCell(value: String, label: String) {
    val colors = Palette.colors
    Column {
        Text(value, style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold), color = colors.ink)
        Text(label, style = KettuType.tag, color = colors.ink3)
    }
}

private val INFO_KEY_VAL_INLINE_GAP = 12.dp
private val INFO_KEY_VAL_STACKED_GAP = 2.dp
private val WINDOWS_DRIVE_ROOT_REGEX = Regex("""^[A-Za-z]:[/\\]+$""")
private const val ZERO_WIDTH_SPACE = '\u200B'

/**
 * Layout mode for a session info metadata row.
 */
internal enum class InfoKeyValLayoutMode {
    /** Label on the leading edge and value on the trailing edge in a single row. */
    Inline,

    /** Label stacked above a full-width value so long values wrap without squeezing the label. */
    Stacked,
}

/**
 * Resolved non-overlapping placement geometry for a session info metadata row.
 */
internal data class InfoKeyValLayoutPlan(
    val mode: InfoKeyValLayoutMode,
    val totalWidthPx: Int,
    val totalHeightPx: Int,
    val labelX: Int,
    val labelY: Int,
    val valueX: Int,
    val valueY: Int,
)

/**
 * Normalizes a session project path for display in the Session info sheet.
 * Preserves full POSIX, Windows drive, and UNC paths while trimming surrounding whitespace
 * and redundant trailing separators outside root paths.
 */
internal fun formatSessionInfoProjectPath(rawPath: String): String {
    val trimmed = rawPath.trim()
    if (trimmed.isEmpty()) return ""
    if (trimmed.all { it == '/' }) return "/"
    if (trimmed.all { it == '\\' }) return if (trimmed.length >= 2) "\\\\" else "\\"
    if (trimmed.all { it == '/' || it == '\\' }) return trimmed.first().toString()
    if (WINDOWS_DRIVE_ROOT_REGEX.matches(trimmed)) {
        return trimmed.substring(0, 3)
    }
    return trimmed.trimEnd('/', '\\')
}

/**
 * Inserts zero-width line-break opportunities after Windows backslash separators so Android text
 * layout wraps deep Windows paths cleanly at directory boundaries rather than breaking right after
 * the drive colon or splitting directory segments mid-word.
 */
internal fun formatWrappablePathForDisplay(path: String): String {
    if ('\\' !in path) return path
    val out = StringBuilder(path.length + 16)
    for (i in path.indices) {
        val ch = path[i]
        out.append(ch)
        if (ch == '\\' && i + 1 < path.length) {
            val next = path[i + 1]
            if (next != '\\' && next != '/' && next != ZERO_WIDTH_SPACE && !next.isWhitespace()) {
                out.append(ZERO_WIDTH_SPACE)
            }
        }
    }
    return out.toString()
}

/**
 * Decides whether a key-value metadata row can fit inline with [inlineGapPx] or must stack
 * vertically so the value never crushes the label into vertical wrapping.
 */
internal fun resolveInfoKeyValMode(
    maxWidthPx: Int,
    labelIntrinsicWidthPx: Int,
    valueIntrinsicWidthPx: Int,
    inlineGapPx: Int,
    forceStacked: Boolean,
): InfoKeyValLayoutMode {
    if (forceStacked) return InfoKeyValLayoutMode.Stacked
    val safeMax = maxWidthPx.coerceAtLeast(0)
    val safeLabel = labelIntrinsicWidthPx.coerceAtLeast(0)
    val safeValue = valueIntrinsicWidthPx.coerceAtLeast(0)
    val safeGap = inlineGapPx.coerceAtLeast(0)
    return if (safeLabel + safeGap + safeValue <= safeMax) {
        InfoKeyValLayoutMode.Inline
    } else {
        InfoKeyValLayoutMode.Stacked
    }
}

/**
 * Computes non-overlapping coordinates and bounds for the measured label and value placeables.
 * Falls back to [InfoKeyValLayoutMode.Stacked] if the measured widths exceed [containerWidthPx].
 */
internal fun resolveInfoKeyValPlacement(
    containerWidthPx: Int,
    labelWidthPx: Int,
    labelHeightPx: Int,
    valueWidthPx: Int,
    valueHeightPx: Int,
    inlineGapPx: Int,
    stackedGapPx: Int,
    preferredMode: InfoKeyValLayoutMode,
): InfoKeyValLayoutPlan {
    val safeContainer = containerWidthPx.coerceAtLeast(0)
    val safeLabelW = labelWidthPx.coerceAtLeast(0)
    val safeLabelH = labelHeightPx.coerceAtLeast(0)
    val safeValueW = valueWidthPx.coerceAtLeast(0)
    val safeValueH = valueHeightPx.coerceAtLeast(0)
    val safeInlineGap = inlineGapPx.coerceAtLeast(0)
    val safeStackedGap = stackedGapPx.coerceAtLeast(0)

    val canPlaceInline = preferredMode == InfoKeyValLayoutMode.Inline &&
        safeLabelW + safeInlineGap + safeValueW <= safeContainer

    return if (canPlaceInline) {
        val totalHeight = max(safeLabelH, safeValueH)
        InfoKeyValLayoutPlan(
            mode = InfoKeyValLayoutMode.Inline,
            totalWidthPx = safeContainer,
            totalHeightPx = totalHeight,
            labelX = 0,
            labelY = (totalHeight - safeLabelH) / 2,
            valueX = (safeContainer - safeValueW).coerceAtLeast(safeLabelW + safeInlineGap),
            valueY = (totalHeight - safeValueH) / 2,
        )
    } else {
        val totalWidth = max(safeContainer, max(safeLabelW, safeValueW))
        val totalHeight = safeLabelH + safeStackedGap + safeValueH
        InfoKeyValLayoutPlan(
            mode = InfoKeyValLayoutMode.Stacked,
            totalWidthPx = totalWidth,
            totalHeightPx = totalHeight,
            labelX = 0,
            labelY = 0,
            valueX = 0,
            valueY = safeLabelH + safeStackedGap,
        )
    }
}

/**
 * Measure policy for [InfoKeyValRow] that keeps short key-value pairs inline with a guaranteed gap
 * and stacks label over full-width value when [forceStacked] is true or inline placement would
 * squeeze the label.
 */
internal fun infoKeyValMeasurePolicy(forceStacked: Boolean): MeasurePolicy =
    MeasurePolicy { measurables, constraints ->
        require(measurables.size == 2) {
            "InfoKeyValRow requires exactly 2 children (label and value)"
        }
        val labelMeasurable = measurables[0]
        val valueMeasurable = measurables[1]
        val inlineGapPx = INFO_KEY_VAL_INLINE_GAP.roundToPx()
        val stackedGapPx = INFO_KEY_VAL_STACKED_GAP.roundToPx()

        val boundedWidth = constraints.hasBoundedWidth
        val maxChildWidth = if (boundedWidth) constraints.maxWidth else Constraints.Infinity
        val childConstraints = Constraints(
            minWidth = 0,
            maxWidth = maxChildWidth,
            minHeight = 0,
            maxHeight = constraints.maxHeight,
        )

        val preferredMode = when {
            forceStacked -> InfoKeyValLayoutMode.Stacked
            !boundedWidth -> InfoKeyValLayoutMode.Inline
            else -> resolveInfoKeyValMode(
                maxWidthPx = constraints.maxWidth,
                labelIntrinsicWidthPx = labelMeasurable.maxIntrinsicWidth(Constraints.Infinity),
                valueIntrinsicWidthPx = valueMeasurable.maxIntrinsicWidth(Constraints.Infinity),
                inlineGapPx = inlineGapPx,
                forceStacked = false,
            )
        }

        val labelPlaceable = labelMeasurable.measure(childConstraints)
        val valuePlaceable = valueMeasurable.measure(childConstraints)

        val containerWidthPx = if (boundedWidth) {
            constraints.maxWidth
        } else {
            val naturalWidth = if (preferredMode == InfoKeyValLayoutMode.Stacked) {
                max(labelPlaceable.width, valuePlaceable.width)
            } else {
                labelPlaceable.width + inlineGapPx + valuePlaceable.width
            }
            naturalWidth.coerceAtLeast(constraints.minWidth)
        }

        val plan = resolveInfoKeyValPlacement(
            containerWidthPx = containerWidthPx,
            labelWidthPx = labelPlaceable.width,
            labelHeightPx = labelPlaceable.height,
            valueWidthPx = valuePlaceable.width,
            valueHeightPx = valuePlaceable.height,
            inlineGapPx = inlineGapPx,
            stackedGapPx = stackedGapPx,
            preferredMode = preferredMode,
        )

        val layoutWidth = plan.totalWidthPx.coerceIn(constraints.minWidth, constraints.maxWidth)
        val layoutHeight = plan.totalHeightPx.coerceIn(constraints.minHeight, constraints.maxHeight)

        layout(layoutWidth, layoutHeight) {
            labelPlaceable.placeRelative(plan.labelX, plan.labelY)
            valuePlaceable.placeRelative(plan.valueX, plan.valueY)
        }
    }

@Composable
private fun InfoKeyValRow(
    label: String,
    value: String,
    stacked: Boolean = false,
) {
    val colors = Palette.colors
    val displayValue = remember(value) { formatWrappablePathForDisplay(value) }
    val measurePolicy = remember(stacked) { infoKeyValMeasurePolicy(forceStacked = stacked) }

    Layout(
        modifier = Modifier.fillMaxWidth(),
        content = {
            Text(
                text = label,
                style = KettuType.facts,
                color = colors.ink3,
            )
            Text(
                text = displayValue,
                style = KettuType.code.copy(fontSize = 12.5.sp, lineHeight = 18.sp),
                color = colors.ink,
            )
        },
        measurePolicy = measurePolicy,
    )
}

// ============================================================================
// 共享工具函数（1:1 复刻 ModelVendor / ModelMenu.split / ModeIcon）
// ============================================================================

private val VENDOR_MARK_RULES: List<Pair<Regex, List<String>>> = listOf(
    Regex("""(?i)claude|\bfable\b|\bopus\b|\bsonnet\b|\bhaiku\b""") to listOf("claude-code"),
    Regex("""(?i)deepseek""") to listOf("deepseek"),
    Regex("""(?i)gemini|gemma""") to listOf("antigravity", "gemini"),
    Regex("""(?i)kimi|moonshot""") to listOf("kimi"),
    Regex("""(?i)\bglm|zhipu""") to listOf("glm"),
    Regex("""(?i)grok""") to listOf("grok"),
    Regex("""(?i)minimax""") to listOf("minimax"),
    Regex("""(?i)qwen""") to listOf("qwen"),
    Regex("""(?i)mistral|devstral|codestral|magistral""") to listOf("mistral-vibe"),
    Regex("""(?i)\bmuse\b""") to listOf("muse"),
    Regex("""(?i)gpt|openai|codex|\bo[1-9]\b|\bastra\b|\bsol\b|\bterra\b|\bluna\b""") to listOf("codex"),
)

internal fun resolveModelVendorMark(choice: ConfigOption.Choice, agentId: String): String {
    val own = agentId.substringBefore("~")
    val baseName = choice.name.split(Regex("""\s+[·(]""")).firstOrNull() ?: choice.name
    for (text in listOf(baseName, choice.value)) {
        val agents = VENDOR_MARK_RULES.firstOrNull { it.first.containsMatchIn(text) }?.second
        if (agents != null) {
            return if (own in agents) agentId else agents.first()
        }
    }
    return agentId
}

private fun inferVendorGroupName(choice: ConfigOption.Choice): String {
    val text = "${choice.name} ${choice.value}".lowercase(Locale.ROOT)
    return when {
        "claude" in text || "opus" in text || "sonnet" in text || "haiku" in text -> "Anthropic"
        "gpt" in text || "openai" in text || "codex" in text || Regex("""\bo[1-9]\b""").containsMatchIn(text) -> "OpenAI"
        "gemini" in text || "gemma" in text -> "Google"
        "deepseek" in text -> "DeepSeek"
        "qwen" in text -> "Qwen"
        "kimi" in text || "moonshot" in text -> "Moonshot"
        "glm" in text -> "Zhipu"
        "grok" in text -> "xAI"
        "mistral" in text -> "Mistral"
        else -> "Other"
    }
}

/** 拆分模型名称与限定词（如 "Opus 4.5 (1M context)" → "Opus 4.5" + "1M context"）。 */
internal fun splitModelChoice(choice: ConfigOption.Choice): Pair<String, String?> {
    val name = choice.name
    val match = Regex("""\s+(?:·|\()""").find(name) ?: return name to choice.description
    val head = name.substring(0, match.range.first)
    var rest = name.substring(match.range.first).trim()
    if (rest.startsWith("·")) rest = rest.removePrefix("·").trim()
    if (rest.startsWith("(") && rest.endsWith(")")) rest = rest.substring(1, rest.length - 1).trim()
    val qualifier = rest.replaceFirstChar { it.uppercase() }
    val combined = listOfNotNull(
        qualifier.takeIf { it.isNotEmpty() },
        choice.description?.takeIf { it.isNotEmpty() },
    ).joinToString(" · ")
    return head to combined.ifEmpty { null }
}

internal fun isFullAccessMode(value: String, name: String): Boolean {
    val text = "$value $name".lowercase(Locale.ROOT)
    return listOf("bypass", "full", "yolo", "danger").any { it in text }
}

/** Picks a permission mode at once, or Full access once verified when the user asked for that. */
internal fun CoroutineScope.pickMode(
    lock: AppLockController?,
    choice: ConfigOption.Choice,
    current: String?,
    pick: () -> Unit,
) {
    if (lock == null || choice.value == current || !isFullAccessMode(choice.value, choice.name)) {
        pick()
        return
    }
    launch { if (lock.mayChooseFullAccess()) pick() }
}

internal fun permissionModeIcon(value: String, name: String): KettuIcon {
    val text = "$value $name".lowercase(Locale.ROOT)
    return when {
        isFullAccessMode(value, name) -> KettuIcon.Alert
        "plan" in text || "read" in text -> KettuIcon.Eye
        "accept" in text || "edit" in text -> KettuIcon.Edit
        "auto" in text -> KettuIcon.ShieldCheck
        else -> KettuIcon.Shield
    }
}

internal fun formatCompactTokenCount(count: Int): String =
    formatCompactTokenCount(count.toLong())

internal fun formatCompactTokenCount(count: Long): String {
    val sign = if (count < 0L) "-" else ""
    val absVal = kotlin.math.abs(count.toDouble())
    return when {
        absVal >= 1_000_000_000_000.0 -> String.format(Locale.US, "%s%.2fT", sign, absVal / 1_000_000_000_000.0)
        absVal >= 1_000_000_000.0 -> String.format(Locale.US, "%s%.2fB", sign, absVal / 1_000_000_000.0)
        absVal >= 1_000_000.0 -> String.format(Locale.US, "%s%.2fM", sign, absVal / 1_000_000.0)
        absVal >= 1_000.0 -> String.format(Locale.US, "%s%.1fk", sign, absVal / 1_000.0)
        else -> count.toString()
    }
}

internal fun formatCountdownMs(remainMs: Double): String {
    val sec = (remainMs / 1000.0).toLong().coerceAtLeast(0L)
    val hours = sec / 3600L
    val mins = (sec % 3600L) / 60L
    val isZh = KettuStrings.isChinese()
    return when {
        hours >= 24L -> {
            val days = hours / 24L
            val remHours = hours % 24L
            if (isZh) {
                if (remHours > 0L) "${days} 天 ${remHours} 小时" else "${days} 天"
            } else {
                "${days}d ${remHours}h"
            }
        }
        hours > 0L -> if (isZh) {
            if (mins > 0L) "${hours} 小时 ${mins} 分钟" else "${hours} 小时"
        } else {
            "${hours}h ${mins}m"
        }
        else -> {
            val m = mins.coerceAtLeast(1L)
            if (isZh) "${m} 分钟" else "${m}m"
        }
    }
}

internal data class SessionPlanLimitRow(
    val window: CardWindow,
    val label: String,
)

internal data class SessionPlanLimitSection(
    val title: String?,
    val rows: List<SessionPlanLimitRow>,
)

internal sealed interface SessionPlanLimitsPresentation {
    data class Flat(val rows: List<SessionPlanLimitRow>) : SessionPlanLimitsPresentation
    data class Grouped(val sections: List<SessionPlanLimitSection>) : SessionPlanLimitsPresentation
}

/**
 * Formats a concise localized period label for a window inside a titled model group section in
 * [SessionInfoSheet] (e.g. "7-day" or "5-hour").
 */
internal fun sessionPlanWindowPeriodLabel(limit: PlanLimit): String = when {
    limit.window == "five_hour" || limit.window == "rolling" || limit.window.startsWith("five_hour_") ->
        KettuStrings.t("5-hour")
    limit.window == "seven_day" || limit.window == "weekly" || limit.window.startsWith("seven_day_") ->
        KettuStrings.t("7-day")
    limit.window == "daily" || limit.window == "1_day" ->
        KettuStrings.t("Daily")
    limit.window == "monthly" ->
        KettuStrings.t("Monthly")
    limit.window == "annual" ->
        KettuStrings.t("Annual")
    else -> limit.label.substringBefore(" · ").ifBlank { limit.window }
}

/**
 * Builds the presentation model for the Plan limits section in [SessionInfoSheet].
 *
 * Accounts composed of multi-window model groups without a plan-wide base pool (such as Google
 * Antigravity) render grouped sections in upstream model-group order with longer periods first
 * inside each group; single base-pool accounts (such as Claude Code, Codex, and OpenCode) keep
 * their flat window list.
 */
internal fun buildSessionPlanLimitsPresentation(
    limits: List<PlanLimit>,
    nowMs: Double,
): SessionPlanLimitsPresentation {
    val groups = limits.cardGroups(nowMs)
    if (groups.isEmpty()) return SessionPlanLimitsPresentation.Flat(emptyList())
    if (!groups.usesModelGroupPresentation()) {
        val windows = limits.cardWindows(nowMs)
        return SessionPlanLimitsPresentation.Flat(
            rows = windows.map { window ->
                SessionPlanLimitRow(
                    window = window,
                    label = window.limit.label.ifBlank { sessionPlanWindowPeriodLabel(window.limit) },
                )
            },
        )
    }

    val hasBasePool = groups.hasTimedBasePool()
    val sections = groups.map { group ->
        val title = when {
            group.scope != null -> group.scope
            hasBasePool -> KettuStrings.t("All models")
            else -> null
        }
        val rows = group.windows.map { window ->
            val label = if (title != null) {
                sessionPlanWindowPeriodLabel(window.limit)
            } else {
                window.limit.label.ifBlank { sessionPlanWindowPeriodLabel(window.limit) }
            }
            SessionPlanLimitRow(window = window, label = label)
        }
        SessionPlanLimitSection(title = title, rows = rows)
    }
    return SessionPlanLimitsPresentation.Grouped(sections)
}

@Composable
private fun SessionPlanLimitWindowRow(
    row: SessionPlanLimitRow,
    nowMs: Double,
    displayMode: PlanLimitDisplayMode = PlanLimitDisplayMode.USED,
) {
    val colors = Palette.colors
    val w = row.window
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        ConcentricLimitRings(
            ratios = listOf(w.percent / 100f),
            size = 20.dp,
            strokeWidth = 2.5.dp,
            showRemaining = displayMode.showsRemaining,
        )
        Column(modifier = Modifier.weight(1f)) {
            Text(row.label, style = KettuType.facts.copy(fontSize = 14.sp), color = colors.ink)
            val reset = w.limit.resetsAt
            if (reset != null && !w.limit.isStale(nowMs)) {
                Text(
                    text = KettuStrings.tf("Resets in %@", formatCountdownMs(reset - nowMs)),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }
        Text(
            text = w.formattedPercent(displayMode),
            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
            color = when (w.level) {
                PlanLimitLevel.BAD -> colors.planBadText
                PlanLimitLevel.WARN -> colors.planWarnText
                PlanLimitLevel.OK -> colors.ink
            },
        )
    }
}
