import type { RefObject } from 'react'
import { ArrowLeft01Icon } from '@hugeicons/core-free-icons'
// Shared unified Agent + Model picker used across New session, Session composer,
// Bot composer, Bot Manage, New Bot and Bot channel entries.
//
// Left rail lists roles (when provided) and agents. Clicking a rail slot only previews
// that agent's card on the right; picking a model switches agent and model together.

import {
  prefersReducedMotion,
  usePrefersReducedMotion,
  useSettingsStore,
} from '@renderer/stores/settings'
import {
  useCallback,
  useEffect,
  useLayoutEffect,
  memo,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type KeyboardEvent,
  type ReactNode,
} from 'react'
import {
  FlashIcon,
  Login03Icon,
  Settings02Icon,
  UserStar01Icon,
  WorkflowSquare01Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { AgentStatus, TuttiRole } from '@shared/agent-host'
import { harnessOf } from '@shared/agents'
import {
  buildProviderEffortOption,
  classifyProviderSwitch,
  decodeProviderModelChoice,
  encodeProviderModelChoice,
  formatContextTokens,
  formatProviderBalance,
  isProviderUnreachable,
  PROVIDER_EFFORT_ID,
  isManagedProviderChoice,
  resolveProviderRoute,
  routeUpstreamProtocol,
  sameSessionProvider,
  supportsModelProviders,
  type ProviderSwitchMode,
  type SessionProviderTarget,
} from '@shared/agent-providers'
import type { ModelProvider, ProviderProtocol } from '@shared/providers'
import {
  booleanConfigValue,
  type AgentId,
  type ConfigOption,
  type HarnessId,
  type SessionProviderView,
} from '@shared/thread'
import { GradientFloor } from '@renderer/components/affect/gradient-floor'
import {
  ModelPicker,
  Swap,
  type PickerModel,
  type PickerSelect,
  type PickerToggle,
} from '@renderer/components/affect/model-picker'
import { ShimmerText } from '@renderer/components/affect/shimmer-loader'
import { AgentDotWrap, AgentMark } from '@renderer/components/agents/agent-mark'
import { AgentMarkHost } from '@renderer/components/agents/agent-mark-host'
import { useAgentDot } from '@renderer/components/agents/use-agent-dot'
import { Spinner } from '@renderer/components/ui/spinner'
import { SettingsGlyph } from '@renderer/features/account/avatar'
import { ModelsWithheld } from '@renderer/features/agents/model-refresh'
import { harnessProblem } from '@renderer/features/agents/harness-problem'
import { EffortAmbientGlow, EffortControl } from '@renderer/features/agents/effort-control'
import { effortGlowRank, kimiEffortLabel } from '@renderer/features/agents/effort-rank'
import { openHarnessPage } from '@renderer/features/agents/problem-fix'
import { usesModelProviders } from '@renderer/features/agents/readiness'
import { dialStops, type SelectOption } from '@renderer/features/session/composer/levels'
import {
  MAIN_MODELS,
  matchesModel,
  modelLists,
  resolveProviderModelName,
} from '@renderer/features/session/composer/model-list'
import { ProviderModelMark } from '@renderer/features/session/composer/model-mark'
import { isSelect } from '@renderer/features/session/composer/options'
import { pickerModels } from '@renderer/features/session/composer/picker-models'
import { modelRating } from '@renderer/features/session/composer/model-ratings'
import {
  formatModelPriceAmount,
  hostOfEndpoints,
} from '@renderer/features/settings/providers/helpers'
import {
  isContextWindowSelect,
  isFast,
  isSpeedSelect,
  isStandardSpeedChoice,
  isUltracode,
  isUltrafastChoice,
  lockedNow,
  useSwitchLine,
} from '@renderer/features/session/composer/switch-options'
import {
  useSelectPick,
  useSelectPicks,
  useSwitchPicks,
  type Select,
} from '@renderer/features/session/composer/use-pick'
import {
  agentPickerRow,
  agentTag,
  type AgentTag,
} from '@renderer/features/session/new-session/agent-tag'
import { suggestedAgent } from '@renderer/features/session/new-session/role-choice'
import {
  agentNeed,
  canStart,
  preparedConfig,
  startConfig,
} from '@renderer/features/session/new-session/start-options'
import { peerSpeedOptionIds } from '@shared/speed-option'
import { useStartModels } from '@renderer/features/session/new-session/use-start-config'
import { openHostSettingsItem } from '@renderer/features/settings/host-sections'
import { Glyph } from '@renderer/features/shell/glyph'
import { confirmCliUpdate } from '@renderer/features/updates/command-confirm-model'
import { useLimitView } from '@renderer/hooks/use-limit-view'
import {
  botPickerLevelsOn,
  ensurePickerHostOptions,
  resolvePickedModelChoice,
  resolveSavedModel,
  resolveTriggerModelName,
  type BotAgentChoice,
} from '@renderer/lib/bot-ui-state'
import { errorMessage } from '@renderer/lib/host'
import { modelSources } from './model-sources'
import { newestLimits } from '@renderer/lib/plan-readings'
import { formatShortcut } from '@renderer/lib/platform'
import { useNow } from '@renderer/lib/use-now'
import { cn } from '@renderer/lib/utils'
import {
  agentKey,
  optionsLoaded,
  optionsOn,
  picksOf,
  useAgentOptionsStore,
} from '@renderer/stores/agent-options'
import {
  recordRecentMenuModel,
  refreshHostProviderModels,
  rememberAgentModelSelection,
  useAgentProviderConfig,
  useRecentMenuModels,
} from '@renderer/stores/agent-providers'
import { agentName as lookupAgentName, usePlanReadings } from '@renderer/stores/agents'
import {
  isPageHidden,
  isWindowBlurred,
  subscribePageVisibility,
  subscribeWindowBlurred,
} from '@renderer/lib/page-visibility'
import { useBackLayer } from '@renderer/stores/back-layers'
import { useOverlayPresence } from '@renderer/stores/overlays'
import { refreshLimits } from '@renderer/stores/usage'
import { openAgentSettings, openSettingsRow } from '@renderer/stores/view'

// Gradient stops come from theme tokens in affect.css (.tutti-ultra-floor).
const ULTRA_STOPS: [string, string, string] = ['currentColor', 'currentColor', 'currentColor']

function subscribeUltraPause(listener: () => void): () => void {
  const unsubVisibility = subscribePageVisibility(listener)
  const unsubBlur = subscribeWindowBlurred(listener)
  let mo: MutationObserver | null = null
  if (typeof MutationObserver !== 'undefined' && typeof document !== 'undefined') {
    mo = new MutationObserver(listener)
    mo.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ['data-page-hidden', 'data-window-blurred', 'data-reduce-motion'],
    })
  }
  return () => {
    unsubVisibility()
    unsubBlur()
    mo?.disconnect()
  }
}

function isUltraPaused(): boolean {
  if (typeof document === 'undefined') return false
  const root = document.documentElement
  return (
    isPageHidden() ||
    isWindowBlurred() ||
    root.hasAttribute('data-page-hidden') ||
    root.hasAttribute('data-window-blurred') ||
    root.dataset.reduceMotion === 'always'
  )
}

const getUltraServerPaused = (): boolean => false

function UltraGradientFloor() {
  const reduced = usePrefersReducedMotion()
  const paused = useSyncExternalStore(subscribeUltraPause, isUltraPaused, getUltraServerPaused)
  return (
    <GradientFloor
      className="tutti-ultra-floor"
      colors={ULTRA_STOPS}
      speed={reduced || paused ? 0 : 4}
    />
  )
}

const REASONING_MODEL_RE = /reasoner|thinking|\br1\b|\bo1\b|\bo3\b|\bo4\b/i
const ROLES_SLOT = '__roles__'
const ROLE_MODEL_PREFIX = 'role:'

type RailSlot = AgentId | typeof ROLES_SLOT

export interface ProviderModelSelection {
  /** Chosen third-party model provider, or null when switching back to official login. */
  provider: ModelProvider | null
  protocol: ProviderProtocol | null
  modelId: string
  modelName: string
  mode: ProviderSwitchMode
}

export interface UnifiedModelPick {
  agentId: AgentId
  /** Selected model option value, or null when selecting an agent that lists no models. */
  modelValue: string | null
  /** Config option id of the model select when known. */
  modelOptionId: string | null
  /** Option changes (effort, model_config selects, switches) made while previewing another agent. */
  pendingOptions: Record<string, string | boolean>
}

export interface AgentModelPickerProps {
  /** Host whose agents and options this picker shows; null for this computer. */
  hostId: string | null
  /** Currently active agent (or pending switch target); null when none is chosen yet. */
  agentId: AgentId | null
  /** Agents shown in the rail. */
  agents: readonly AgentStatus[]
  /** Live config options for `agentId` (New session start config or Session config). */
  config?: readonly ConfigOption[] | null
  /** Omit effort for a model-only choice. Null selects the agent's default effort. */
  botChoice?: (Pick<BotAgentChoice, 'agentId' | 'model'> & { effort?: string | null }) | null
  /** Whether a turn is currently running (locks idle-only switches and selects). */
  running?: boolean
  /** Disables switching to agents other than `lockedAgentId ?? agentId` (e.g. mid-turn). */
  switchLocked?: boolean
  /** Agent that stays unlocked while `switchLocked` is true. */
  lockedAgentId?: AgentId | null
  /** Controlled open state. */
  open?: boolean
  onOpenChange?: (open: boolean) => void
  side?: 'top' | 'bottom'
  align?: 'start' | 'end'
  className?: string
  /** Show warning dot and label on trigger when current model is out of credit. */
  outOfCredit?: boolean
  /** Tint trigger model name in accent color while an agent switch is pending. */
  pendingSwitch?: boolean
  /** Session's original agent while a pending switch is active (for "stay on X" caption). */
  originalAgentId?: AgentId | null
  /** Session's live config for `originalAgentId` while a pending switch is active. */
  originalConfig?: readonly ConfigOption[] | null
  /** Surface context for foot captions. */
  surface: 'newSession' | 'session' | 'bot' | 'assign'
  /** Bot name when `surface === 'bot'`. */
  owner?: string
  /** Roles offered in New session (hidden in Workflow mode, Session, and Bots). */
  roles?: readonly TuttiRole[]
  activeRoleRef?: string | null
  onChooseRole?: (role: TuttiRole, suggested: AgentId | null) => void
  /** Active third-party model provider for `agentId`. */
  activeProvider?: SessionProviderView | null
  /** Underlying live session provider used to classify cross-provider switches. */
  sessionProvider?: SessionProviderView | null
  /** Whether the session already has turns (controls cross-provider handoff notices). */
  hasTurns?: boolean
  /** Called when a standard model (or "Use agent" fallback) is chosen. */
  onPickModel?: (pick: UnifiedModelPick) => void
  /** Called when an option (effort / select / boolean switch) changes on the active agent. */
  onChangeOption?: Select
  /** Called when a model in a provider-grouped menu is chosen. */
  onPickProvider?: (
    agentId: AgentId,
    selection: ProviderModelSelection,
    pendingOptions: Record<string, string | boolean>,
  ) => void
  /** Bot-mode choice update callback. */
  onBotChange?: (next: BotAgentChoice) => void
  /** Additional loading state for the currently active agent (e.g. prepared session opening). */
  readingCurrent?: boolean
  /** Hide the trigger button when opened from `@` or an inline assignment chip. */
  hideTrigger?: boolean
  /** External anchor element when `hideTrigger` is true. */
  anchorRef?: RefObject<HTMLElement | null> | (() => HTMLElement | null)
  /** Keep popover open when single-clicking a model row (Option A two-step confirm in assignment mode). */
  closeOnSelect?: boolean
  /** Optional back-to-`@` button rendered at the top of the left agent rail. */
  onBackToMenu?: () => void
  /** Notified whenever the viewed agent slot in the rail changes. */
  onViewedAgentChange?: (agentId: AgentId) => void
  /** Additional setting rows rendered directly beneath Thinking Level (e.g. Permission mode row). */
  extraSettings?: ReactNode
  /** Custom footer action (e.g. Insert / Update button). */
  footerAction?: ReactNode
  /** Side-docked panel beside the picker (mutually exclusive with More models). */
  sidePanel?: ReactNode | ((side: 'left' | 'right') => ReactNode)
  /** Notified when More models opens or closes. */
  onFlyOpenChange?: (open: boolean) => void
  /** Increment to imperatively close More models. */
  closeFlyToken?: number
  /** Intercepts Escape; returning true keeps the picker open. */
  onEscape?: () => boolean
  /** Double-click or Enter confirm callback when `closeOnSelect` is false. */
  onConfirmPick?: (next: BotAgentChoice) => void
  /** Optional footer idle caption override. */
  idleCaptionOverride?: string
}

const isModelOption = (o: ConfigOption): o is SelectOption => o.category === 'model' && isSelect(o)
const isEffortOption = (o: ConfigOption): o is SelectOption =>
  o.category === 'thought_level' && isSelect(o)
const isModelConfigSelect = (o: ConfigOption): o is SelectOption =>
  o.category === 'model_config' && isSelect(o)

function modelHasReasoning(modelId: string | null | undefined, provider?: ModelProvider): boolean {
  if (!modelId) return false
  const listed = provider?.models.find((m) => m.id === modelId)
  if (listed?.reasoning !== undefined) return listed.reasoning === true
  return REASONING_MODEL_RE.test(modelId)
}

function resolveProviderProtocol(
  harnessId: ReturnType<typeof harnessOf>,
  activeProvider: SessionProviderView | null,
  activeProviderRecord: ModelProvider | undefined,
): ProviderProtocol {
  if (activeProvider?.protocol) return activeProvider.protocol
  if (activeProviderRecord) {
    const protocol = routeUpstreamProtocol(resolveProviderRoute(harnessId, activeProviderRecord))
    if (protocol) return protocol
  }
  return 'anthropic'
}

function resolveProviderEffortOption({
  harnessId,
  providerView,
  providerRecord,
  fallbackOption,
  known,
  supported,
  pickedValue,
}: {
  harnessId: HarnessId | null
  providerView: SessionProviderView | null
  providerRecord: ModelProvider | undefined
  fallbackOption: SelectOption | undefined
  known: Record<string, ConfigOption> | undefined
  supported?: boolean
  pickedValue?: string
}): SelectOption | undefined {
  if (!harnessId || !providerView) return fallbackOption
  const model = providerRecord?.models.find((m) => m.id === providerView.model) ?? {
    id: providerView.model,
  }
  const option = buildProviderEffortOption(
    harnessId,
    model,
    pickedValue ?? String(fallbackOption?.value ?? ''),
    providerView.protocol,
    known?.[providerView.model]?.choices?.map((choice) => choice.value),
  )
  if (!option || !isSelect(option)) return undefined
  if (option.id === PROVIDER_EFFORT_ID && !supported) return undefined
  return option
}

/** Loading placeholder shown while initial agents/options are still being discovered. */
export function ModelMenuLoading() {
  const { t } = useTranslation('composer')
  return (
    <span
      role="status"
      className="inline-flex h-7 animate-in items-center gap-1.5 px-1.5 text-[13px] font-medium text-muted-foreground fade-in fill-mode-backwards delay-200 animation-duration-(--duration-base)"
    >
      <Spinner aria-hidden className="size-3.5 shrink-0" />
      <span className="truncate shimmer">{t('controls.readingModels')}</span>
    </span>
  )
}

function overlayConfig(
  base: readonly ConfigOption[],
  overrides: Readonly<Record<string, string | boolean>> | undefined,
): ConfigOption[] {
  if (!overrides || Object.keys(overrides).length === 0) return [...base]
  return base.map((opt) => (opt.id in overrides ? { ...opt, value: overrides[opt.id]! } : opt))
}

export const AgentModelPicker = memo(function AgentModelPicker({
  hostId,
  agentId,
  agents,
  config,
  botChoice,
  running = false,
  switchLocked = false,
  lockedAgentId,
  open: controlledOpen,
  onOpenChange,
  side = 'top',
  align = 'end',
  className,
  outOfCredit = false,
  pendingSwitch = false,
  originalAgentId = null,
  originalConfig,
  surface,
  owner,
  roles,
  activeRoleRef = null,
  onChooseRole,
  activeProvider: suppliedProvider = null,
  sessionProvider,
  hasTurns = false,
  onPickModel,
  onChangeOption,
  onPickProvider,
  onBotChange,
  readingCurrent = false,
  hideTrigger = false,
  anchorRef,
  closeOnSelect = true,
  onBackToMenu,
  onViewedAgentChange,
  extraSettings,
  footerAction,
  sidePanel,
  onFlyOpenChange,
  closeFlyToken,
  onEscape,
  onConfirmPick,
  idleCaptionOverride,
}: AgentModelPickerProps) {
  const { t } = useTranslation('composer')
  const { t: tSession } = useTranslation('session')
  const { t: tAgents } = useTranslation('agents')
  const effortStyle = useSettingsStore((s) => s.settings.appearance.effortStyle)
  const effortGlow = useSettingsStore((s) => s.settings.appearance.effortGlow)

  const isBotMode = botChoice !== undefined && botChoice !== null
  const modelOnly = isBotMode && botChoice.effort === undefined
  const activeProvider = useMemo<SessionProviderView | null>(() => {
    if (!botChoice) return suppliedProvider
    const decoded = decodeProviderModelChoice(botChoice.model ?? '')
    return decoded ? { providerId: decoded.providerId, model: decoded.modelId } : null
  }, [botChoice, suppliedProvider])
  const activeAgentId: AgentId | null = isBotMode ? botChoice.agentId : agentId
  const effectiveLockedId = lockedAgentId !== undefined ? lockedAgentId : activeAgentId
  const hasRoles = Boolean(roles && roles.length > 0 && onChooseRole)

  const [innerOpen, setInnerOpen] = useState(false)
  const isOpen = controlledOpen ?? innerOpen
  const defaultViewedSlot = useCallback((): RailSlot => {
    if (activeAgentId && agents.some((a) => a.id === activeAgentId)) return activeAgentId
    const firstStartable = agents.find(canStart)
    if (firstStartable) return firstStartable.id
    if (agents[0]) return agents[0].id
    return activeAgentId ?? ROLES_SLOT
  }, [activeAgentId, agents])

  const [viewed, setViewed] = useState<RailSlot>(defaultViewedSlot)
  const [cardEnter, setCardEnter] = useState<'up' | 'down' | null>(null)
  const [focusListToken, setFocusListToken] = useState(0)
  // Uncommitted option edits while previewing another agent before picking a model on it.
  const [viewOverrides, setViewOverrides] = useState<
    Partial<Record<AgentId, Record<string, string | boolean>>>
  >({})
  const [viewBotEffort, setViewBotEffort] = useState<Partial<Record<AgentId, string | null>>>({})
  const [settledSyncKey, setSettledSyncKey] = useState<string | null>(null)
  const [retryNonce, setRetryNonce] = useState(0)
  const railRef = useRef<HTMLDivElement>(null)

  const changeOpen = useCallback(
    (next: boolean) => {
      if (next) {
        setViewed(defaultViewedSlot())
        setCardEnter(null)
        setViewOverrides({})
        setViewBotEffort({})
      }
      setInnerOpen(next)
      onOpenChange?.(next)
    },
    [defaultViewedSlot, onOpenChange],
  )

  // Reset viewed slot if parent opens the picker via controlled `open`.
  const wasOpenRef = useRef(isOpen)
  useEffect(() => {
    if (isOpen && !wasOpenRef.current) {
      setViewed(defaultViewedSlot())
      setCardEnter(null)
      setViewOverrides({})
      setViewBotEffort({})
    }
    wasOpenRef.current = isOpen
  }, [isOpen, defaultViewedSlot])

  useOverlayPresence(isOpen, { dismissible: true })
  useBackLayer(isOpen, () => changeOpen(false))

  const slotOrder = useMemo<RailSlot[]>(
    () => [...(hasRoles ? [ROLES_SLOT as RailSlot] : []), ...agents.map((a): RailSlot => a.id)],
    [hasRoles, agents],
  )

  const handleViewSlot = useCallback(
    (next: RailSlot) => {
      if (next === viewed) return
      const prevIdx = slotOrder.indexOf(viewed)
      const nextIdx = slotOrder.indexOf(next)
      setCardEnter(prevIdx >= 0 && nextIdx >= 0 ? (nextIdx > prevIdx ? 'down' : 'up') : null)
      setViewed(next)
      if (next !== ROLES_SLOT) onViewedAgentChange?.(next)
    },
    [viewed, slotOrder, onViewedAgentChange],
  )

  const isRolesView = hasRoles && viewed === ROLES_SLOT
  const shownStatus = isRolesView
    ? undefined
    : (agents.find((a) => a.id === viewed) ??
      (activeAgentId ? agents.find((a) => a.id === activeAgentId) : undefined) ??
      agents[0])
  const shownId: AgentId | null = isRolesView ? null : (shownStatus?.id ?? activeAgentId)
  const viewingCurrent = !isRolesView && shownId !== null && shownId === activeAgentId
  const recentMenuModels = useRecentMenuModels(hostId, shownId)

  // Cached agent options & first-read hydration for viewed and active agents.
  const ownOptions = useAgentOptionsStore((s) =>
    activeAgentId ? optionsOn(s, hostId)[activeAgentId] : undefined,
  )
  const shownOptions = useAgentOptionsStore((s) =>
    shownId ? optionsOn(s, hostId)[shownId] : undefined,
  )
  const shownStoredPicks = useAgentOptionsStore((s) =>
    shownId && surface === 'newSession' ? picksOf(s, hostId, shownId) : undefined,
  )
  const cacheRead = useAgentOptionsStore((s) => optionsLoaded(s, hostId))
  const firstRead = useAgentOptionsStore((s) =>
    shownId ? s.firstReads[agentKey(hostId, shownId)] : undefined,
  )
  const shownNeed = shownStatus ? agentNeed(shownStatus) : null
  const signInRequired = shownNeed === 'sign-in'
  const syncKey =
    shownId &&
    ((hostId !== null && !cacheRead) ||
      (isOpen &&
        !signInRequired &&
        shownNeed !== 'update' &&
        shownNeed !== 'blocked' &&
        shownNeed !== 'failed' &&
        (!shownOptions || shownOptions.provisional)))
      ? `${hostId ?? ''}\0${shownId}\0${isOpen ? '1' : '0'}\0${shownOptions?.provisional ? 'p' : 'm'}\0${retryNonce}`
      : null
  const syncingOptions = syncKey !== null && settledSyncKey !== syncKey

  useEffect(() => {
    if (!syncKey || !shownId) return
    let cancelled = false
    void ensurePickerHostOptions(hostId, shownId, { open: isOpen, signInRequired }).finally(() => {
      if (!cancelled) setSettledSyncKey(syncKey)
    })
    return () => {
      cancelled = true
    }
  }, [syncKey, isOpen, hostId, shownId, signInRequired])

  const { providers: hostProviders, configs: providerConfigs } = useAgentProviderConfig(
    hostId,
    activeAgentId,
  )
  const sources = useMemo(
    () =>
      new Map(
        agents.map(
          (agent) =>
            [agent.id, modelSources(agent, providerConfigs[agent.id], hostProviders)] as const,
        ),
      ),
    [agents, providerConfigs, hostProviders],
  )
  const shownSource = shownId ? sources.get(shownId) : undefined
  // A provider-only session does not use the harness's native plan.
  useEffect(() => {
    if (!isOpen) return
    for (const status of agents) {
      if (
        status.state !== 'ready' ||
        !status.capabilities.reports ||
        sources.get(status.id)?.custom
      )
        continue
      refreshLimits(status.id, hostId).catch((error: unknown) =>
        console.warn(`Could not read the plan limits: ${errorMessage(error)}`),
      )
    }
    // Only on opening; statuses update live while open.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, hostId])

  // Tags & limits for rail alert dots, tooltips, and head badges.
  const now = useNow()
  const limitView = useLimitView()
  const readings = usePlanReadings()
  const agentIds = useMemo(() => agents.map((a) => a.id), [agents])
  const startModels = useStartModels(hostId, agentIds)
  const tags = useMemo(
    () =>
      new Map(
        agents.map((status) => [
          status.id,
          agentTag(status, {
            customApi: Boolean(sources.get(status.id)?.custom),
            apiProblem: sources.get(status.id)?.apiProblem === true,
            now,
            view: limitView,
            limits: newestLimits(readings, status),
            model: startModels.get(status.id),
          }),
        ]),
      ),
    [agents, now, limitView, readings, startModels, sources],
  )
  const shownTag = shownId ? (tags.get(shownId) ?? null) : null

  const nameOf = useCallback(
    (id: AgentId) => agents.find((a) => a.id === id)?.name ?? lookupAgentName(id, hostId),
    [agents, hostId],
  )

  // ---------- Current agent state (for the trigger — never changes while previewing other agents) ----------

  const activeStatus = activeAgentId ? agents.find((a) => a.id === activeAgentId) : undefined
  const activeDot = useAgentDot(activeAgentId ?? 'claude-code', hostId)
  const activeProviderRecord = activeProvider
    ? hostProviders.find((p) => p.id === activeProvider.providerId)
    : undefined

  const currentConfig: readonly ConfigOption[] = useMemo(() => {
    if (isBotMode) return ownOptions?.config ?? []
    if (config && config.length > 0) return config
    return ownOptions?.config ?? []
  }, [isBotMode, config, ownOptions?.config])

  const activeHarnessId = activeAgentId ? harnessOf(activeAgentId) : null
  const currentModelOpt = currentConfig.find(isModelOption)
  const rawCurrentEffortOpt = currentConfig.find(isEffortOption)
  const confirmedEffort =
    surface === 'session' &&
    !!rawCurrentEffortOpt &&
    sameSessionProvider(activeProvider, sessionProvider)
  const currentEffortOpt = useMemo(
    () =>
      isBotMode || confirmedEffort
        ? rawCurrentEffortOpt
        : resolveProviderEffortOption({
            harnessId: activeHarnessId,
            providerView: activeProvider,
            providerRecord: activeProviderRecord,
            supported: activeStatus?.customProviderEffort,
            fallbackOption: rawCurrentEffortOpt,
            known: ownOptions?.levels,
          }),
    [
      isBotMode,
      confirmedEffort,
      rawCurrentEffortOpt,
      ownOptions?.levels,
      activeHarnessId,
      activeProvider,
      activeProviderRecord,
      activeStatus?.customProviderEffort,
    ],
  )
  const currentSelectOpts = currentConfig.filter(isModelConfigSelect)
  const currentSwitchOpts = currentConfig.filter((o) => o.type === 'boolean')

  const noopSelect: Select = useCallback(() => Promise.resolve(true), [])
  const currentOptionHandler = onChangeOption ?? noopSelect
  const [curModelVal, pickCurModel] = useSelectPick(currentModelOpt, currentOptionHandler, {
    showPending: true,
  })
  const [curEffortVal, pickCurEffort] = useSelectPick(currentEffortOpt, currentOptionHandler)
  const curSelectPicks = useSelectPicks(currentOptionHandler)
  const curSwitchPicks = useSwitchPicks(currentOptionHandler)

  // Bot-mode trigger calculations.
  const botOwnModel = isBotMode ? resolveSavedModel(ownOptions, botChoice.model) : undefined
  const botOwnLists = useMemo(
    () =>
      isBotMode
        ? modelLists(ownOptions?.config?.find(isModelOption)?.choices ?? [], botOwnModel)
        : null,
    [isBotMode, ownOptions, botOwnModel],
  )
  const botOwnLevels =
    isBotMode && !modelOnly ? botPickerLevelsOn(ownOptions, botOwnModel) : undefined
  const botOwnDial =
    isBotMode && botOwnLevels
      ? dialStops(botOwnLevels, botChoice.effort ?? (botOwnLevels.value as string | undefined))
      : null

  // Standard (New session / Session) trigger calculations.
  const currentLists = useMemo(
    () =>
      isBotMode
        ? null
        : modelLists(currentModelOpt?.choices ?? [], curModelVal, {
            pinned: ownOptions?.pinned,
          }),
    [isBotMode, currentModelOpt?.choices, curModelVal, ownOptions?.pinned],
  )
  const currentDial =
    !isBotMode && currentEffortOpt ? dialStops(currentEffortOpt, curEffortVal) : null

  const triggerModelName = (() => {
    if (!activeAgentId) return tSession('newSession.chooseAgentShort')
    if (activeProvider) {
      const entry = activeProviderRecord?.models.find((m) => m.id === activeProvider.model)
      return resolveProviderModelName(activeProvider.model, entry?.name, currentLists?.all)
    }
    if (isBotMode && botOwnLists) {
      return resolveTriggerModelName(
        botOwnLists.chosen,
        botOwnLists.all,
        botChoice.model,
        activeStatus?.name,
        activeAgentId,
      )
    }
    return currentLists?.chosen?.name ?? activeStatus?.name ?? nameOf(activeAgentId)
  })()

  // Some gateways append the same account label to both names. Keep the full
  // model in the picker and tooltip, but show that label once on the trigger.
  const triggerProvider = activeProviderRecord?.name
  const accountAt = triggerProvider?.lastIndexOf(' · ') ?? -1
  const suffix = triggerProvider && accountAt > 0 ? triggerProvider.slice(accountAt) : ''
  const triggerText =
    activeProvider &&
    suffix.length > 3 &&
    triggerModelName.length > suffix.length &&
    triggerModelName.endsWith(suffix)
      ? triggerModelName.slice(0, -suffix.length)
      : triggerModelName

  const triggerDial = isBotMode ? botOwnDial : currentDial
  const triggerEffortLabel = (() => {
    if (!triggerDial) return null
    const stop = triggerDial.stops.find((s) => s.value === triggerDial.shown)
    return stop && !stop.isDefault ? kimiEffortLabel(activeHarnessId, stop.name) : null
  })()

  const triggerFlags = useMemo(
    () =>
      isBotMode
        ? []
        : currentSwitchOpts
            .filter((o) => isFast(o))
            .map((o) => ({
              id: o.id,
              label: o.name,
              on: curSwitchPicks.valueOf(o),
              icon: <Glyph icon={FlashIcon} />,
            })),
    [isBotMode, currentSwitchOpts, curSwitchPicks],
  )

  const triggerBadges = useMemo(
    () =>
      isBotMode
        ? []
        : currentSelectOpts.map((o) => {
            const speed = isSpeedSelect(o)
            const contextWindow = isContextWindowSelect(o)
            const val = curSelectPicks.valueOf(o)
            const idx = o.choices.findIndex((c) => c.value === val)
            const choice = idx >= 0 ? o.choices[idx] : undefined
            const activeSpeed = Boolean(choice && speed && !isStandardSpeedChoice(choice.value))
            const intense = Boolean(
              activeSpeed &&
              choice &&
              (isUltrafastChoice(choice.value) || isUltrafastChoice(choice.name)),
            )
            const expandedContext = Boolean(choice && contextWindow && idx > 0)
            return {
              id: o.id,
              active: activeSpeed || expandedContext,
              label: choice?.name ?? '',
              tone: intense ? ('intense' as const) : ('accent' as const),
              icon: activeSpeed ? <Glyph icon={FlashIcon} size={11} /> : undefined,
            }
          }),
    [isBotMode, currentSelectOpts, curSelectPicks],
  )

  const triggerIndicators = useMemo(
    () =>
      isBotMode
        ? []
        : currentSwitchOpts
            .filter((o) => !isFast(o) && !!o.indicator)
            .map((o) => {
              const on = curSwitchPicks.valueOf(o)
              const ultra = isUltracode(o)
              return {
                id: o.id,
                on,
                label: o.name,
                node:
                  on && ultra ? (
                    <ShimmerText className="tutti-ultra-text" duration={2.4}>
                      {o.name}
                    </ShimmerText>
                  ) : (
                    o.name
                  ),
              }
            }),
    [isBotMode, currentSwitchOpts, curSwitchPicks],
  )

  const activeRole = hasRoles ? (roles?.find((r) => r.ref === activeRoleRef) ?? null) : null

  // Blur-in animation for the trigger glyph only when the active agent/provider changes after mount.
  const glyphIdentity = `${activeAgentId ?? ''}:${activeProvider?.providerId ?? ''}`
  const prevGlyphIdentityRef = useRef(glyphIdentity)
  const [glyphAnimGen, setGlyphAnimGen] = useState(0)
  useEffect(() => {
    if (prevGlyphIdentityRef.current !== glyphIdentity) {
      prevGlyphIdentityRef.current = glyphIdentity
      setGlyphAnimGen((g) => g + 1)
    }
  }, [glyphIdentity])

  const triggerMorphKey = [
    activeAgentId ?? '',
    activeProvider?.providerId ?? '',
    triggerModelName,
    triggerEffortLabel ?? '',
    triggerFlags.map((f) => (f.on ? f.id : '')).join(','),
    triggerBadges.map((b) => (b.active ? `${b.id}:${b.label}` : '')).join(','),
    triggerIndicators.map((i) => (i.on ? i.id : '')).join(','),
    activeRole?.ref ?? '',
  ].join('|')

  // ---------- Viewed card state (models, providers, effort, selects, toggles, non-ready cards) ----------

  const { providers: shownProviders, config: shownProviderConfig } = useAgentProviderConfig(
    hostId,
    shownId,
  )
  const shownHarnessId = shownId ? harnessOf(shownId) : null
  const providerCapable = Boolean(
    !isRolesView &&
    shownHarnessId &&
    supportsModelProviders(shownHarnessId, shownStatus?.customAcpProvider === true),
  )

  const shownConfig: readonly ConfigOption[] = useMemo(() => {
    if (isRolesView || !shownId) return []
    if (isBotMode) return shownOptions?.config ?? []
    if (viewingCurrent) return currentConfig
    if (shownId === originalAgentId && originalConfig && originalConfig.length > 0) {
      const overrides = viewOverrides[shownId]
      return overrides && Object.keys(overrides).length > 0
        ? preparedConfig(
            originalConfig,
            shownOptions?.levels ?? {},
            overrides,
            shownOptions?.noLevels,
            shownOptions?.speeds,
            shownOptions?.noSpeeds,
            shownOptions?.rememberedEfforts,
          )
        : overlayConfig(originalConfig, overrides)
    }
    if (!shownOptions) return []
    const mergedPicks = { ...(shownStoredPicks ?? {}), ...(viewOverrides[shownId] ?? {}) }
    return startConfig(shownOptions, mergedPicks, { startMode: true })
  }, [
    isRolesView,
    shownId,
    isBotMode,
    shownOptions,
    viewingCurrent,
    currentConfig,
    originalAgentId,
    originalConfig,
    viewOverrides,
    shownStoredPicks,
  ])

  const hasLiveCurrentConfig = Boolean(viewingCurrent && !isBotMode && config && config.length > 0)
  const reading = Boolean(
    !isRolesView &&
    shownId &&
    !signInRequired &&
    shownNeed !== 'update' &&
    shownNeed !== 'blocked' &&
    shownNeed !== 'failed' &&
    (shownNeed === 'installing' ||
      (viewingCurrent && readingCurrent && !hasLiveCurrentConfig) ||
      (!hasLiveCurrentConfig &&
        !shownOptions &&
        (syncingOptions || !cacheRead || !firstRead || firstRead.reading))),
  )

  // The live provider's launch aliases and private catalog are not official choices.
  const browsingCustom = viewingCurrent && !!activeProvider
  const shownModelOpt = browsingCustom
    ? shownOptions?.config.find(isModelOption)
    : shownConfig.find(isModelOption)
  const rawShownEffortOpt = isBotMode
    ? botPickerLevelsOn(
        shownOptions,
        viewingCurrent ? botOwnModel : resolveSavedModel(shownOptions, null),
      )
    : shownConfig.find(isEffortOption)
  const shownSelectOpts = isBotMode ? [] : shownConfig.filter(isModelConfigSelect)
  const shownSwitchOpts = isBotMode ? [] : shownConfig.filter((o) => o.type === 'boolean')

  const shownModelValue = isBotMode
    ? viewingCurrent
      ? botOwnModel
      : undefined
    : viewingCurrent
      ? curModelVal
      : shownModelOpt
        ? String(shownModelOpt.value)
        : undefined

  const shownLists = useMemo(
    () =>
      modelLists(
        shownModelOpt?.choices.filter(
          (c) => !isManagedProviderChoice(c, shownHarnessId ?? undefined),
        ) ?? [],
        browsingCustom ? undefined : shownModelValue,
        {
          pinned: shownOptions?.pinned,
          ...(isBotMode ? { recent: shownOptions?.recent } : {}),
        },
      ),
    [
      shownModelOpt?.choices,
      shownHarnessId,
      browsingCustom,
      shownModelValue,
      shownOptions?.pinned,
      shownOptions?.recent,
      isBotMode,
    ],
  )

  const basePicker = useMemo<ReturnType<typeof pickerModels>>(
    () =>
      shownId ? pickerModels(shownLists, shownId, t) : { models: [], more: [], byValue: new Map() },
    [shownLists, shownId, t],
  )

  const providerById = useMemo(
    () => new Map(shownProviders.map((provider) => [provider.id, provider])),
    [shownProviders],
  )

  const boundProviders = useMemo(() => {
    if (!providerCapable || !shownHarnessId) return []
    const items: Array<{
      provider: ModelProvider
      protocol: ProviderProtocol
      mainModel: string
    }> = []
    for (const binding of shownProviderConfig.bindings) {
      const provider = providerById.get(binding.providerId)
      if (!provider) continue
      const route = resolveProviderRoute(shownHarnessId, provider, binding)
      const protocol = routeUpstreamProtocol(route)
      if (!protocol) continue
      items.push({ provider, protocol, mainModel: binding.mainModel ?? '' })
    }
    return items
  }, [providerCapable, shownHarnessId, shownProviderConfig.bindings, providerById])

  const shownActiveProvider: SessionProviderView | null = viewingCurrent ? activeProvider : null
  const shownActiveProviderId = shownActiveProvider?.providerId ?? null

  const refreshProviderIdsKey = useMemo(() => {
    const ids = new Set<string>(boundProviders.map((b) => b.provider.id))
    if (shownActiveProviderId) ids.add(shownActiveProviderId)
    return [...ids].join(',')
  }, [boundProviders, shownActiveProviderId])

  useEffect(() => {
    if (!isOpen || !refreshProviderIdsKey) return
    void refreshHostProviderModels(hostId, refreshProviderIdsKey.split(','))
  }, [isOpen, hostId, refreshProviderIdsKey])
  const shownBaseProvider: SessionProviderView | null = viewingCurrent
    ? sessionProvider !== undefined
      ? sessionProvider
      : activeProvider
    : shownId === originalAgentId
      ? (sessionProvider ?? null)
      : null

  const useGroupedMenu =
    providerCapable &&
    (boundProviders.length > 0 || shownActiveProvider !== null || shownBaseProvider !== null)

  const shownActiveProviderRecord = shownActiveProvider
    ? providerById.get(shownActiveProvider.providerId)
    : undefined
  const shownEffortOpt = isBotMode
    ? resolveProviderEffortOption({
        harnessId: shownHarnessId,
        providerView: shownActiveProvider,
        providerRecord: activeProviderRecord,
        supported: shownStatus?.customProviderEffort,
        known: shownOptions?.levels,
        pickedValue: botChoice.effort ?? undefined,
        fallbackOption: rawShownEffortOpt,
      })
    : viewingCurrent
      ? currentEffortOpt
      : rawShownEffortOpt
  const shownBaseProviderRecord = shownBaseProvider
    ? providerById.get(shownBaseProvider.providerId)
    : undefined

  const currentProviderTarget = useMemo<SessionProviderTarget>(
    () =>
      shownBaseProvider && shownHarnessId
        ? {
            kind: 'provider',
            providerId: shownBaseProvider.providerId,
            protocol: resolveProviderProtocol(
              shownHarnessId,
              shownBaseProvider,
              shownBaseProviderRecord,
            ),
            model: shownBaseProvider.model,
          }
        : { kind: 'official' },
    [shownBaseProvider, shownHarnessId, shownBaseProviderRecord],
  )

  const actualModelChoice = shownModelOpt
    ? shownModelOpt.choices.find((choice) => choice.value === String(shownModelOpt.value))
    : undefined
  const currentReasoning = shownBaseProvider
    ? modelHasReasoning(shownBaseProvider.model, shownBaseProviderRecord)
    : modelHasReasoning(
        actualModelChoice?.modelId ?? (shownModelOpt ? String(shownModelOpt.value) : undefined),
      )
  const officialAccountLabel =
    shownStatus?.account && shownStatus.account.kind !== 'none' ? shownStatus.account.label : null

  const activeMenuSelectionId = useMemo(() => {
    if (isRolesView) return activeRoleRef ? `${ROLE_MODEL_PREFIX}${activeRoleRef}` : ''
    if (!viewingCurrent) return ''
    if (useGroupedMenu && shownActiveProvider) {
      return encodeProviderModelChoice(shownActiveProvider.providerId, shownActiveProvider.model)
    }
    return shownLists.chosen?.value ?? ''
  }, [
    isRolesView,
    activeRoleRef,
    viewingCurrent,
    useGroupedMenu,
    shownActiveProvider,
    shownLists.chosen?.value,
  ])

  const groupedSplit = useMemo<{
    direct: PickerModel[]
    more: PickerModel[]
    sources: ReadonlyMap<string, RowSource>
    order?: readonly string[]
    hasFavorites?: boolean
  }>(() => {
    if (!useGroupedMenu || !shownHarnessId || !shownId) {
      return { direct: basePicker.models, more: basePicker.more, sources: new Map() }
    }
    const allRows: PickerModel[] = []
    // Where each row's model comes from: told in the card head, not by headings in the list.
    const sources = new Map<string, RowSource>()
    const turnsApply = viewingCurrent && hasTurns
    const officialAll = [...basePicker.models, ...basePicker.more]

    if (officialAll.length > 0 && (isBotMode || shownSource?.official !== false)) {
      const officialGroup = t('providers.officialGroup')
      const officialRow = shownStatus ? agentPickerRow(shownStatus) : null
      const officialSource: RowSource = {
        key: '',
        title: officialRow?.tier || officialGroup,
        detail: officialRow?.account ?? null,
      }
      const officialMode = classifyProviderSwitch({
        harnessId: shownHarnessId,
        hasTurns: turnsApply,
        current: currentProviderTarget,
        next: { kind: 'official' },
        currentHasReasoning: currentReasoning,
      })
      for (const m of officialAll) {
        const caption =
          officialMode.kind === 'handoff'
            ? t('providers.handoffToOfficialCaption', {
                plan: officialAccountLabel ?? officialGroup,
              })
            : (m.description ?? m.name)
        allRows.push({
          ...m,
          description: [officialGroup, m.description].filter(Boolean).join(' · '),
          group: undefined,
          tag: undefined,
          separated: undefined,
          hideUnratedLabel: true,
          caption,
        })
        sources.set(m.id, officialSource)
      }
    }

    const seenProviderIds = new Set<string>()
    for (const { provider, protocol, mainModel } of boundProviders) {
      seenProviderIds.add(provider.id)
      const isUnreachable = isProviderUnreachable(provider)
      const isAuthBad = provider.status.state === 'auth_error'
      const isDown = isUnreachable || isAuthBad
      const balance = formatProviderBalance(provider.balance, t('providers.balanceUnlimited'))
      const providerSource: RowSource = {
        key: provider.id,
        title: provider.name,
        detail: isUnreachable
          ? t('providers.notRunning')
          : isAuthBad
            ? t('providers.authErrorShort')
            : balance
              ? t('providers.balanceShort', { amount: balance })
              : null,
        warn: isDown,
      }
      const binding = shownProviderConfig.bindings.find((b) => b.providerId === provider.id)
      const available = provider.models.filter(
        (m) =>
          !m.missingUpstream &&
          resolveProviderRoute(shownHarnessId, provider, binding, m).kind !== 'unavailable',
      )
      const enabled = available.filter((m) => m.enabled)
      const candidateModels = enabled.length > 0 ? [...enabled] : [...available]
      const ensureIds = [
        shownActiveProvider?.providerId === provider.id ? shownActiveProvider.model : '',
        provider.models.length === 0 ? mainModel : '',
      ].filter(Boolean)
      for (const id of ensureIds) {
        if (!candidateModels.some((m) => m.id === id)) {
          candidateModels.unshift({
            id,
            name: id,
            contextWindow: null,
            price: null,
            enabled: true,
            source: 'custom',
          })
        }
      }

      const host = hostOfEndpoints(provider.endpoints)
      const downCaption = isUnreachable
        ? t('providers.downCaptionLocal', { name: provider.name, host })
        : isAuthBad
          ? t('providers.authErrorCaption', { name: provider.name })
          : null

      for (const entry of candidateModels) {
        const switchMode = classifyProviderSwitch({
          harnessId: shownHarnessId,
          hasTurns: turnsApply,
          current: currentProviderTarget,
          next: {
            kind: 'provider',
            providerId: provider.id,
            protocol,
            model: entry.id,
          },
          currentHasReasoning: currentReasoning,
        })
        const isRouterAuto = provider.isLocal && entry.id.toLowerCase() === 'auto'
        const displayName = resolveProviderModelName(entry.id, entry.name, shownLists.all)
        const rating = isRouterAuto ? null : modelRating({ value: entry.id, name: displayName })
        const ctx =
          entry.contextWindow && !(shownHarnessId === 'codex' && entry.codexKeepsWindow)
            ? formatContextTokens(entry.contextWindow)
            : null
        const desc = isRouterAuto
          ? t('providers.routerModelDesc', { name: provider.name })
          : [provider.name, displayName !== entry.id ? entry.id : '', ctx]
              .filter(Boolean)
              .join(' · ') || undefined
        const priceInfo = entry.price
          ? t('providers.modelPriceCaption', {
              input: formatModelPriceAmount(entry.price.input, entry.price.currency),
              output: formatModelPriceAmount(entry.price.output, entry.price.currency),
            })
          : null
        const infoParts = [provider.name, ctx, priceInfo].filter(Boolean).join(' · ')
        const caption = downCaption
          ? downCaption
          : switchMode.kind === 'handoff'
            ? t('providers.handoffToProviderCaption', { info: infoParts })
            : switchMode.kind === 'same-protocol'
              ? t('providers.nextTurnCaption', { info: infoParts })
              : infoParts

        const rowId = encodeProviderModelChoice(provider.id, entry.id)
        allRows.push({
          id: rowId,
          name: displayName,
          ...(desc ? { description: desc } : {}),
          icon: (
            <ProviderModelMark
              modelId={entry.id}
              modelName={displayName}
              providerName={provider.name}
              providerIcon={provider.icon}
              presetId={provider.presetId}
              isLocal={provider.isLocal}
              agentId={shownId}
            />
          ),
          ...(rating ?? {}),
          hideUnratedLabel: true,
          ...(isDown ? { disabled: true } : {}),
          caption,
        })
        sources.set(rowId, providerSource)
      }
    }

    if (shownActiveProvider && !seenProviderIds.has(shownActiveProvider.providerId)) {
      const activeName = shownActiveProviderRecord?.name ?? shownActiveProvider.providerId
      const activeEntry = shownActiveProviderRecord?.models.find(
        (m) => m.id === shownActiveProvider.model,
      )
      const activeDisplayName = resolveProviderModelName(
        shownActiveProvider.model,
        activeEntry?.name,
        shownLists.all,
      )
      const activeCtx =
        activeEntry?.contextWindow && !(shownHarnessId === 'codex' && activeEntry.codexKeepsWindow)
          ? formatContextTokens(activeEntry.contextWindow)
          : null
      const activeDesc =
        [
          activeName,
          activeDisplayName !== shownActiveProvider.model ? shownActiveProvider.model : '',
          activeCtx,
        ]
          .filter(Boolean)
          .join(' · ') || undefined
      const rating = modelRating({
        value: shownActiveProvider.model,
        name: activeDisplayName,
      })
      const activeId = encodeProviderModelChoice(
        shownActiveProvider.providerId,
        shownActiveProvider.model,
      )
      sources.set(activeId, {
        key: shownActiveProvider.providerId,
        title: activeName,
        detail: null,
      })
      allRows.push({
        id: activeId,
        name: activeDisplayName,
        ...(activeDesc ? { description: activeDesc } : {}),
        icon: (
          <ProviderModelMark
            modelId={shownActiveProvider.model}
            modelName={activeDisplayName}
            providerName={activeName}
            providerIcon={shownActiveProviderRecord?.icon}
            presetId={shownActiveProviderRecord?.presetId}
            isLocal={shownActiveProviderRecord?.isLocal}
            agentId={shownId}
          />
        ),
        ...(rating ?? {}),
        hideUnratedLabel: true,
      })
    }

    const duplicates = new Map<string, number>()
    for (const row of allRows) duplicates.set(row.name, (duplicates.get(row.name) ?? 0) + 1)
    for (const [i, row] of allRows.entries()) {
      if (duplicates.get(row.name) === 1) continue
      const decoded = decodeProviderModelChoice(row.id)
      const source = sources.get(row.id)
      const label = [source?.title, decoded?.modelId ?? row.id]
        .filter((part) => part && part !== row.name)
        .join(' · ')
      if (label) allRows[i] = { ...row, name: row.name + ' · ' + label }
    }

    // Honor the agent's pinned favorites first when set; otherwise rank by active model,
    // recent use, and healthy sources in turn so every working source is represented.
    const pinnedRows = (shownOptions?.pinned ?? [])
      .map((id) => allRows.find((r) => r.id === id))
      .filter((r): r is PickerModel => Boolean(r))
      .slice(0, MAIN_MODELS)

    if (pinnedRows.length > 0) {
      const direct: PickerModel[] = [...pinnedRows]
      const activeRow = activeMenuSelectionId
        ? allRows.find((r) => r.id === activeMenuSelectionId)
        : undefined
      if (activeRow && !direct.includes(activeRow)) {
        direct.push({
          ...activeRow,
          tag: t('controls.currentTag'),
          separated: true,
        })
      }
      const directSet = new Set(direct.map((r) => r.id))
      const more = allRows.filter((r) => !directSet.has(r.id))
      return { direct, more, sources, hasFavorites: true }
    }

    const ranked: PickerModel[] = []
    const rank = (row: PickerModel | undefined) => {
      if (row && !ranked.includes(row)) ranked.push(row)
    }
    if (activeMenuSelectionId) rank(allRows.find((r) => r.id === activeMenuSelectionId))
    for (const recentId of recentMenuModels) {
      rank(allRows.find((r) => r.id === recentId && !r.disabled))
    }
    const healthyGroups = new Map<string, PickerModel[]>()
    for (const row of allRows) {
      if (row.disabled) continue
      const key = sources.get(row.id)?.key ?? ''
      healthyGroups.set(key, [...(healthyGroups.get(key) ?? []), row])
    }
    const longest = Math.max(0, ...[...healthyGroups.values()].map((list) => list.length))
    for (let round = 0; round < longest; round++) {
      for (const list of healthyGroups.values()) rank(list[round])
    }
    allRows.forEach(rank)

    const direct = ranked.slice(0, MAIN_MODELS)
    const more = ranked.slice(MAIN_MODELS)
    // Shown in source order (official first, then each provider) whatever the card fills with.
    return { direct, more, sources, order: allRows.map((r) => r.id), hasFavorites: false }
  }, [
    useGroupedMenu,
    isBotMode,
    shownSource?.official,
    shownHarnessId,
    shownId,
    basePicker.models,
    basePicker.more,
    shownLists.all,
    viewingCurrent,
    hasTurns,
    officialAccountLabel,
    shownStatus,
    currentProviderTarget,
    currentReasoning,
    boundProviders,
    shownProviderConfig.bindings,
    shownActiveProvider,
    shownActiveProviderRecord,
    activeMenuSelectionId,
    recentMenuModels,
    shownOptions?.pinned,
    t,
  ])

  const groupedModels = groupedSplit.direct
  const groupedMore = groupedSplit.more
  const rowSources = groupedSplit.sources

  // Roles list (when viewing the top Roles slot in New session).
  const startableAgents = useMemo(() => agents.filter(canStart), [agents])
  const roleRows = useMemo<PickerModel[]>(() => {
    if (!isRolesView || !roles) return []
    return roles.map((role) => {
      const { agent, model, effort } = role.suggests
      const found = suggestedAgent(startableAgents, agent)
      const suggests = [found ? nameOf(found) : agent, model, effort].filter(Boolean)
      const subtitle =
        suggests.length > 0 ? suggests.join(' · ') : tSession('newSession.role.anyAgent')
      return {
        id: `${ROLE_MODEL_PREFIX}${role.ref}`,
        name: role.title,
        description: subtitle,
        icon: <Glyph icon={UserStar01Icon} size={16} />,
        caption: role.description || subtitle,
      }
    })
  }, [isRolesView, roles, startableAgents, nameOf, tSession])

  // Effort, selects, switches, actions for the viewed card.
  const shownEffortValue = (() => {
    if (isRolesView || !shownId) return undefined
    if (isBotMode) {
      return viewingCurrent
        ? (botChoice.effort ?? (shownEffortOpt?.value as string | undefined))
        : (viewBotEffort[shownId] ?? (shownEffortOpt?.value as string | undefined))
    }
    if (viewingCurrent) return curEffortVal
    return shownEffortOpt ? String(shownEffortOpt.value) : undefined
  })()
  const shownDial =
    !modelOnly && shownEffortOpt ? dialStops(shownEffortOpt, shownEffortValue) : null
  const shownEfforts =
    !isRolesView && !reading && shownDial
      ? shownDial.stops.map((s) => ({
          id: s.value,
          label: kimiEffortLabel(shownHarnessId, s.name),
          ...(s.isDefault ? { trigger: false as const } : {}),
        }))
      : []

  const effortUnsupported = Boolean(
    !modelOnly &&
    !isRolesView &&
    !reading &&
    shownId &&
    !shownEffortOpt &&
    ((shownActiveProvider &&
      (shownHarnessId === 'codex' ||
        shownHarnessId === 'claude-code' ||
        shownHarnessId === 'pi')) ||
      (shownModelOpt &&
        shownModelOpt.choices.length > 0 &&
        (harnessOf(shownId) === 'claude-code' ||
          Object.keys(shownOptions?.levels ?? {}).length > 0))),
  )

  const handleEffortChange = (next: string) => {
    if (!shownId) return
    if (isBotMode) {
      const stop = shownDial?.stops.find((s) => s.value === next)
      const effort = !stop || stop.isDefault ? null : next
      if (viewingCurrent) onBotChange?.({ ...botChoice, effort })
      else setViewBotEffort((all) => ({ ...all, [shownId]: effort }))
      return
    }
    if (!shownEffortOpt) return
    if (viewingCurrent) {
      pickCurEffort(next)
    } else {
      setViewOverrides((all) => ({
        ...all,
        [shownId]: { ...(all[shownId] ?? {}), [shownEffortOpt.id]: next },
      }))
    }
  }

  const switchLine = useSwitchLine(shownStatus?.harnessName ?? (shownId ? nameOf(shownId) : ''))
  const shownSelects: PickerSelect[] = isRolesView
    ? []
    : shownSelectOpts.map((o) => {
        const speed = isSpeedSelect(o)
        const contextWindow = isContextWindowSelect(o)
        const value = viewingCurrent ? curSelectPicks.valueOf(o) : String(o.value)
        const disabled = viewingCurrent ? lockedNow(o, running) : false
        return {
          id: o.id,
          label: o.name,
          hint: o.description ?? o.name,
          value,
          disabled,
          choices: o.choices.map((c, index) => {
            const activeSpeed = speed && !isStandardSpeedChoice(c.value)
            const intense = activeSpeed && (isUltrafastChoice(c.value) || isUltrafastChoice(c.name))
            const expandedContext = contextWindow && index > 0
            return {
              id: c.value,
              label: c.name,
              hint: c.description ?? o.description ?? c.name,
              ...(activeSpeed
                ? {
                    trigger: true,
                    icon: <Glyph icon={FlashIcon} size={11} />,
                    tone: intense ? ('intense' as const) : ('accent' as const),
                  }
                : expandedContext
                  ? { trigger: true, tone: 'accent' as const }
                  : {}),
            }
          }),
          onChange: (nextVal) => {
            if (!shownId) return
            if (viewingCurrent) curSelectPicks.pick(o, nextVal)
            else {
              setViewOverrides((all) => {
                const next = { ...(all[shownId] ?? {}), [o.id]: nextVal }
                for (const peerId of peerSpeedOptionIds(o.id)) delete next[peerId]
                return { ...all, [shownId]: next }
              })
            }
          },
        }
      })

  const shownToggles: PickerToggle[] = isRolesView
    ? []
    : shownSwitchOpts.map((o) => {
        const ultra = isUltracode(o)
        const on = viewingCurrent ? curSwitchPicks.valueOf(o) : booleanConfigValue(o) === true
        const disabled = viewingCurrent ? lockedNow(o, running) : false
        return {
          id: o.id,
          label: o.name,
          icon: (
            <Glyph icon={isFast(o) ? FlashIcon : ultra ? WorkflowSquare01Icon : Settings02Icon} />
          ),
          hint: switchLine(o, viewingCurrent && running) ?? o.name,
          on,
          disabled,
          flag: isFast(o),
          indicator: !isFast(o) && !!o.indicator,
          ...(ultra
            ? {
                onLabel: (
                  <ShimmerText className="tutti-ultra-text" duration={2.4}>
                    {o.name}
                  </ShimmerText>
                ),
                effect: <UltraGradientFloor />,
              }
            : {}),
        }
      })

  // Non-ready or 0-model state card body.
  const hasCardSettings = Boolean(
    shownEfforts.length > 0 ||
    effortUnsupported ||
    shownSelects.length > 0 ||
    shownToggles.length > 0,
  )

  const handleUseWithoutModels = () => {
    if (!shownId) return
    const pendingOpts = viewOverrides[shownId] ?? {}
    if (isBotMode) {
      onBotChange?.({ agentId: shownId, model: null, effort: viewBotEffort[shownId] ?? null })
    } else {
      onPickModel?.({
        agentId: shownId,
        modelValue: null,
        modelOptionId: null,
        pendingOptions: pendingOpts,
      })
    }
    changeOpen(false)
  }

  const hasBoundProviders = useGroupedMenu && boundProviders.length > 0
  const signInBlocks = shownNeed === 'sign-in' && !hasBoundProviders

  const nativeDefault =
    isBotMode && !useGroupedMenu && !!shownOptions && !shownModelOpt?.choices.length
  const noModels = nativeDefault ? t('agentPicker.nativeDefault') : t('controls.noModels')
  const cardBody: ReactNode = (() => {
    if (isRolesView || !shownStatus || !shownId) return undefined
    const row = agentPickerRow(shownStatus)
    if (signInBlocks) {
      const modelProviders = usesModelProviders(shownStatus)
      const title = modelProviders
        ? t('agentPicker.noProviderTitle', { agent: shownStatus.name })
        : t('agentPicker.signedOutTitle', { agent: shownStatus.name })
      const desc =
        hostId !== null
          ? t('agentPicker.signedOutRemoteDesc')
          : modelProviders
            ? t('agentPicker.noProviderDesc')
            : row.tier
              ? t('agentPicker.signedOutTierDesc', { tier: row.tier })
              : t('agentPicker.signedOutDesc')
      return (
        <div className="tutti-agent-picker__state">
          <AgentMark agent={shownStatus.id} size={28} hostId={hostId} />
          <div className="tutti-agent-picker__state-title">{title}</div>
          <div className="tutti-agent-picker__state-desc">{desc}</div>
          {hostId === null && (
            <button
              type="button"
              className="tutti-agent-picker__state-btn"
              onClick={() => {
                changeOpen(false)
                openAgentSettings(shownStatus.id)
              }}
            >
              <Glyph icon={Login03Icon} size={14} />
              <span>
                {modelProviders
                  ? tSession('newSession.picker.tag.addProvider')
                  : tSession('newSession.picker.tag.signIn')}
              </span>
            </button>
          )}
        </div>
      )
    }
    if (shownNeed === 'update') {
      const updating = shownStatus.task?.kind === 'update' && shownStatus.task.state === 'running'
      const desc =
        shownTag?.title ??
        tSession('newSession.picker.needsUpdate', { problem: tAgents('problem.tooOld') })
      return (
        <div className="tutti-agent-picker__state">
          <AgentMark agent={shownStatus.id} size={28} hostId={hostId} />
          <div className="tutti-agent-picker__state-title">
            {updating
              ? tSession('newSession.picker.tag.updating')
              : t('agentPicker.updateTitle', { agent: shownStatus.name })}
          </div>
          <div className="tutti-agent-picker__state-desc">{desc}</div>
          {!updating && hostId === null && (
            <button
              type="button"
              className="tutti-agent-picker__state-btn"
              onClick={() => {
                changeOpen(false)
                if (shownStatus.cli?.update) void confirmCliUpdate(shownStatus)
                else openHarnessPage(shownStatus, hostId)
              }}
            >
              <span>{tSession('newSession.picker.tag.update')}</span>
            </button>
          )}
        </div>
      )
    }
    if (shownNeed === 'blocked') {
      const problem = harnessProblem(shownStatus)
      return (
        <div className="tutti-agent-picker__state">
          <AgentMark agent={shownStatus.id} size={28} hostId={hostId} />
          <div className="tutti-agent-picker__state-title">
            {t('agentPicker.blockedTitle', { agent: shownStatus.name })}
          </div>
          <div className="tutti-agent-picker__state-desc">
            {problem?.text ?? shownTag?.title ?? ''}
          </div>
          {hostId === null && (
            <button
              type="button"
              className="tutti-agent-picker__state-btn"
              onClick={() => {
                changeOpen(false)
                openHarnessPage(shownStatus, hostId)
              }}
            >
              <span>{tSession('newSession.picker.tag.fix')}</span>
            </button>
          )}
        </div>
      )
    }
    if (shownNeed === 'failed') {
      return (
        <div className="tutti-agent-picker__state">
          <AgentMark agent={shownStatus.id} size={28} hostId={hostId} />
          <div className="tutti-agent-picker__state-title">
            {t('agentPicker.failedTitle', { agent: shownStatus.name })}
          </div>
          <div className="tutti-agent-picker__state-desc">
            {shownStatus.detail ?? tSession('newSession.picker.failed')}
          </div>
          {hostId === null && (
            <button
              type="button"
              className="tutti-agent-picker__state-btn"
              onClick={() => {
                changeOpen(false)
                openAgentSettings(shownStatus.id)
              }}
            >
              <span>{t('agentPicker.openSettings')}</span>
            </button>
          )}
        </div>
      )
    }
    if (
      !reading &&
      !useGroupedMenu &&
      basePicker.models.length === 0 &&
      !hasCardSettings &&
      (!viewingCurrent || Boolean(firstRead?.error && !shownOptions))
    ) {
      const readError = firstRead?.error && !shownOptions
      return (
        <div className="tutti-agent-picker__state">
          <AgentMark agent={shownStatus.id} size={28} hostId={hostId} />
          <div className="tutti-agent-picker__state-title">
            {readError ? t('agentPicker.readFailed', { agent: shownStatus.name }) : noModels}
          </div>
          <div className="tutti-agent-picker__state-actions">
            {readError && (
              <button
                type="button"
                className="tutti-agent-picker__state-btn tutti-agent-picker__state-btn--quiet"
                onClick={() => setRetryNonce((n) => n + 1)}
              >
                <span>{t('agentPicker.retry')}</span>
              </button>
            )}
            {canStart(shownStatus) && !viewingCurrent && (
              <button
                type="button"
                className="tutti-agent-picker__state-btn"
                onClick={handleUseWithoutModels}
              >
                <span>{t('agentPicker.useAgent', { agent: shownStatus.name })}</span>
              </button>
            )}
          </div>
        </div>
      )
    }
    return undefined
  })()

  const resolveBotModePick = (pickedId: string): BotAgentChoice | null => {
    if (!shownId || !isBotMode) return null
    const wanted = (viewingCurrent ? botChoice.effort : viewBotEffort[shownId]) ?? null
    const decoded = decodeProviderModelChoice(pickedId)
    if (decoded && shownHarnessId) {
      const bound = boundProviders.find((item) => item.provider.id === decoded.providerId)
      const provider = bound?.provider ?? providerById.get(decoded.providerId)
      if (!bound) return null
      const effort = resolveProviderEffortOption({
        harnessId: shownHarnessId,
        providerView: {
          providerId: decoded.providerId,
          model: decoded.modelId,
          protocol: bound.protocol,
        },
        providerRecord: provider,
        supported: shownStatus?.customProviderEffort,
        pickedValue: wanted ?? undefined,
        fallbackOption: undefined,
        known: shownOptions?.levels,
      })
      const nextEffort = typeof effort?.value === 'string' ? effort.value : null
      recordRecentMenuModel(hostId, shownId, pickedId)
      return {
        agentId: shownId,
        model: encodeProviderModelChoice(decoded.providerId, decoded.modelId),
        effort: nextEffort,
      }
    }
    return resolvePickedModelChoice(shownId, pickedId, basePicker.byValue, shownOptions, wanted)
  }

  // Model / Role selection handler.
  const handlePick = (pickedId: string) => {
    if (isRolesView) {
      const ref = pickedId.slice(ROLE_MODEL_PREFIX.length)
      const picked = roles?.find((r) => r.ref === ref)
      if (picked && onChooseRole) {
        onChooseRole(picked, suggestedAgent(startableAgents, picked.suggests.agent))
      }
      return
    }
    if (!shownId) return
    if (isBotMode) {
      const choice = resolveBotModePick(pickedId)
      if (choice) onBotChange?.(choice)
      return
    }
    const pendingOpts = viewingCurrent ? {} : (viewOverrides[shownId] ?? {})
    recordRecentMenuModel(hostId, shownId, pickedId)
    const decoded = decodeProviderModelChoice(pickedId)
    if (decoded && shownHarnessId) {
      const bound = boundProviders.find((item) => item.provider.id === decoded.providerId)
      const provider = bound?.provider ?? providerById.get(decoded.providerId)
      if (!provider) return
      const binding = shownProviderConfig.bindings.find((b) => b.providerId === provider.id)
      const entry = provider.models.find((m) => m.id === decoded.modelId)
      const protocol = routeUpstreamProtocol(
        resolveProviderRoute(shownHarnessId, provider, binding, entry),
      )
      if (!protocol) return
      const mode = classifyProviderSwitch({
        harnessId: shownHarnessId,
        hasTurns: viewingCurrent && hasTurns,
        current: currentProviderTarget,
        next: {
          kind: 'provider',
          providerId: provider.id,
          protocol,
          model: decoded.modelId,
        },
        currentHasReasoning: currentReasoning,
      })
      const modelEntry = provider.models.find((m) => m.id === decoded.modelId)
      void rememberAgentModelSelection(hostId, shownId, {
        kind: 'provider',
        providerId: provider.id,
        model: decoded.modelId,
      })
      onPickProvider?.(
        shownId,
        {
          provider,
          protocol,
          modelId: decoded.modelId,
          modelName: resolveProviderModelName(decoded.modelId, modelEntry?.name, shownLists.all),
          mode,
        },
        pendingOpts,
      )
      return
    }
    // Remember switching back to official only when this agent already uses providers (preserves zero-intrusion passthrough).
    if (
      shownProviderConfig.defaultSelection?.kind === 'provider' ||
      shownProviderConfig.bindings.length > 0
    ) {
      void rememberAgentModelSelection(hostId, shownId, {
        kind: 'official',
        model: pickedId,
      })
    }
    if (
      viewingCurrent &&
      (shownActiveProvider || shownBaseProvider) &&
      onPickProvider &&
      shownHarnessId
    ) {
      const mode = classifyProviderSwitch({
        harnessId: shownHarnessId,
        hasTurns,
        current: currentProviderTarget,
        next: { kind: 'official' },
        currentHasReasoning: currentReasoning,
      })
      const read = basePicker.byValue.get(pickedId)
      onPickProvider(
        shownId,
        {
          provider: null,
          protocol: null,
          modelId: pickedId,
          modelName: read?.name ?? pickedId,
          mode,
        },
        {},
      )
      return
    }
    if (viewingCurrent) {
      pickCurModel(pickedId)
      return
    }
    onPickModel?.({
      agentId: shownId,
      modelValue: pickedId,
      modelOptionId: shownModelOpt?.id ?? null,
      pendingOptions: pendingOpts,
    })
  }

  const shownAnyRated =
    !isRolesView &&
    !cardBody &&
    !reading &&
    (useGroupedMenu
      ? groupedModels
      : basePicker.models.concat(!shownLists.hasFavorites ? basePicker.more : [])
    ).some((m) => m.speed !== undefined || m.quality !== undefined || m.cost !== undefined)

  const idleCaption: string | undefined = (() => {
    if (idleCaptionOverride !== undefined) return idleCaptionOverride
    if (isRolesView) return t('agentPicker.rolesCaption')
    if (!shownStatus || !shownId) return undefined
    if (signInBlocks) {
      return usesModelProviders(shownStatus)
        ? t('agentPicker.addProviderCaption', { agent: shownStatus.name })
        : t('agentPicker.signInCaption', { agent: shownStatus.name })
    }
    if (viewingCurrent || nativeDefault) return undefined
    if (surface === 'bot') {
      return t('agentPicker.switchBot', { name: owner ?? '', agent: shownStatus.name })
    }
    if (surface === 'session') {
      if (pendingSwitch && originalAgentId && shownId === originalAgentId) {
        return t('agentPicker.stayOnSession', { agent: shownStatus.name })
      }
      return t('agentPicker.switchSession', { agent: shownStatus.name })
    }
    if (surface === 'assign') return undefined
    return t('agentPicker.switchNewSession', { agent: shownStatus.name })
  })()

  const selectedListValue = activeMenuSelectionId

  const busyText = reading
    ? shownNeed === 'installing'
      ? tSession('newSession.picker.tag.installing')
      : t('agentPicker.reading', { agent: shownId ? nameOf(shownId) : '' })
    : undefined

  const triggerAriaLabel = (() => {
    if (outOfCredit) return t('controls.modelOutOfCredit')
    if (!activeAgentId) return t('agentPicker.labelEmpty')
    const agName = nameOf(activeAgentId)
    if (triggerModelName === agName) return t('agentPicker.labelAgentOnly', { agent: agName })
    return t('agentPicker.label', { agent: agName, model: triggerModelName })
  })()

  const focusRail = useCallback(() => {
    railRef.current
      ?.querySelector<HTMLElement>(`[data-slot-id="${CSS.escape(viewed)}"]`)
      ?.focus({ preventScroll: true })
  }, [viewed])

  return (
    <AgentMarkHost.Provider value={hostId}>
      <div data-composer-own className={cn('contents', className)}>
        <ModelPicker
          className="tutti-model-picker tutti-agent-picker"
          side={side}
          align={align}
          open={isOpen}
          onOpenChange={changeOpen}
          cardKey={viewed}
          cardEnter={cardEnter}
          cardBody={cardBody}
          fillList={
            !isRolesView && (useGroupedMenu ? !groupedSplit.hasFavorites : !shownLists.hasFavorites)
          }
          order={useGroupedMenu ? groupedSplit.order : undefined}
          allowReselect={isRolesView || !closeOnSelect}
          hideTrigger={hideTrigger}
          anchorRef={anchorRef}
          closeOnSelect={closeOnSelect}
          onDoublePick={
            onConfirmPick && isBotMode
              ? (pickedId) => {
                  const next = resolveBotModePick(pickedId)
                  if (next) onConfirmPick(next)
                }
              : undefined
          }
          onEnterConfirm={
            onConfirmPick && isBotMode
              ? (pickedId) => {
                  const next = resolveBotModePick(pickedId)
                  if (next) onConfirmPick(next)
                }
              : undefined
          }
          extraSettings={extraSettings}
          footerAction={footerAction}
          sidePanel={sidePanel}
          onFlyOpenChange={onFlyOpenChange}
          closeFlyToken={closeFlyToken}
          onEscape={onEscape}

          triggerMorphKey={triggerMorphKey}
          triggerPending={pendingSwitch}
          focusListToken={focusListToken}
          onFocusRail={focusRail}
          triggerLead={outOfCredit ? <span aria-hidden className="tutti-model-warn" /> : undefined}
          trigger={
            activeAgentId ? (
              <>
                <span className="ui-mdpc__glyph tutti-agent-picker__glyph" aria-hidden="true">
                  <span
                    key={glyphAnimGen}
                    className={glyphAnimGen > 0 ? 'tutti-agent-picker__glyph-in' : undefined}
                  >
                    <AgentDotWrap color={activeDot} size={14}>
                      <AgentMark agent={activeAgentId} size={14} hostId={hostId} />
                    </AgentDotWrap>
                  </span>
                </span>
                {activeProvider && (
                  <span className="kmp-prov">
                    {activeProviderRecord?.name ?? activeProvider.providerId}
                  </span>
                )}
                <span className="ui-mdpc__name" title={triggerModelName}>
                  <Swap id={`${activeAgentId}:${triggerModelName}`}>{triggerText}</Swap>
                </span>
                {triggerFlags.map((flag) => (
                  <span
                    key={flag.id}
                    className="ui-mdpc__flag"
                    data-on={flag.on ? '' : undefined}
                    aria-hidden="true"
                  >
                    <span>{flag.icon}</span>
                  </span>
                ))}
                {triggerBadges.map((badge) => (
                  <span
                    key={badge.id}
                    className="ui-mdpc__unfold"
                    data-on={badge.active ? '' : undefined}
                    aria-hidden="true"
                  >
                    <span className="ui-mdpc__unfold-inner">
                      <span className="ui-mdpc__badge" data-tone={badge.tone}>
                        {badge.icon}
                        <span>{badge.label}</span>
                      </span>
                    </span>
                  </span>
                ))}
                {triggerEffortLabel && (
                  <span className="ui-mdpc__detail">
                    <Swap id={triggerEffortLabel}>{triggerEffortLabel}</Swap>
                  </span>
                )}
                {triggerIndicators.map((ind) => (
                  <span
                    key={ind.id}
                    className="ui-mdpc__unfold"
                    data-on={ind.on ? '' : undefined}
                    aria-hidden="true"
                  >
                    <span className="ui-mdpc__detail">· {ind.node}</span>
                  </span>
                ))}
                {activeRole && (
                  <span
                    className="ui-mdpc__detail tutti-agent-picker__role-detail"
                    title={activeRole.title}
                  >
                    <Glyph icon={UserStar01Icon} size={11} />
                    <span>{activeRole.title}</span>
                  </span>
                )}
              </>
            ) : (
              <span className="ui-mdpc__name">
                <Swap id="choose-agent">{tSession('newSession.chooseAgentShort')}</Swap>
              </span>
            )
          }
          triggerLabel={triggerAriaLabel}
          rail={
            <UnifiedRail
              railRef={railRef}
              open={isOpen}
              agents={agents}
              viewed={viewed}
              current={activeAgentId}
              switchLocked={switchLocked}
              lockedAgentId={effectiveLockedId}
              hasRoles={hasRoles}
              activeRoleTitle={activeRole?.title ?? null}
              tags={tags}
              sources={sources}
              hostId={hostId}
              onBackToMenu={onBackToMenu}
              onView={handleViewSlot}
              onFocusList={() => setFocusListToken((n) => n + 1)}
              onManage={() => {
                changeOpen(false)
                openHostSettingsItem(hostId, 'agents', shownId)
              }}
            />
          }
          head={(row, pointing) => (
            <UnifiedHead
              isRoles={isRolesView}
              status={shownStatus}
              tag={shownTag}
              showCols={shownAnyRated}
              source={row ? rowSources.get(row.id) : undefined}
              aboutRow={pointing}
              hasProvider={hasBoundProviders}
            />
          )}
          listFooter={
            isOpen &&
            !isRolesView &&
            !reading &&
            !cardBody &&
            shownStatus &&
            !shownActiveProvider ? (
              <ModelsWithheld
                hostId={hostId}
                status={shownStatus}
                onLeave={() => changeOpen(false)}
                className="px-2 py-1 text-xs"
              />
            ) : undefined
          }
          busy={busyText}
          idleCaption={idleCaption}
          models={isRolesView ? roleRows : reading || cardBody ? [] : groupedModels}
          more={
            isRolesView || reading || cardBody ? [] : useGroupedMenu ? groupedMore : basePicker.more
          }
          moreFilter={(m, query) => {
            const read = basePicker.byValue.get(m.id)
            if (read && matchesModel(read, query)) return true
            const hay = `${m.group ?? ''} ${m.name} ${m.id}`.toLowerCase()
            return query
              .toLowerCase()
              .split(/\s+/)
              .every((word) => hay.includes(word))
          }}
          value={selectedListValue}
          onChange={handlePick}
          efforts={shownEfforts}
          effort={shownDial?.shown ?? ''}
          onEffortChange={handleEffortChange}
          effortLabel={
            shownActiveProvider
              ? t('controls.effort')
              : shownEffortOpt?.name || t('controls.effort')
          }
          effortHint={
            isBotMode ? undefined : t('controls.effortHint', { shortcut: formatShortcut('Alt+E') })
          }
          effortUnavailable={effortUnsupported ? t('controls.effortUnsupported') : undefined}
          effortUnavailableHint={
            effortUnsupported ? t('controls.effortUnsupportedHint') : undefined
          }
          effortSlot={
            !isRolesView &&
            !reading &&
            !cardBody &&
            (shownEfforts.length > 0 || effortUnsupported) ? (
              <EffortControl
                levels={shownEfforts}
                value={shownDial?.shown ?? ''}
                onChange={handleEffortChange}
                label={
                  shownActiveProvider
                    ? t('controls.effort')
                    : shownEffortOpt?.name || t('controls.effort')
                }
                style={effortStyle}
                unavailable={effortUnsupported ? t('controls.effortUnsupported') : undefined}
                unavailableHint={
                  effortUnsupported ? t('controls.effortUnsupportedHint') : undefined
                }
                disabled={
                  viewingCurrent && shownEffortOpt ? lockedNow(shownEffortOpt, running) : false
                }
                appearanceMenu={{
                  onStyleChange: (next) => {
                    void useSettingsStore.getState().update({ appearance: { effortStyle: next } })
                  },
                  effortGlow,
                  onGlowChange: (checked) => {
                    void useSettingsStore.getState().update({ appearance: { effortGlow: checked } })
                  },
                  onOpenSettings: () => {
                    changeOpen(false)
                    openSettingsRow('appearance', null, 'effort-style')
                  },
                }}
              />
            ) : undefined
          }
          ambientEffect={(() => {
            if (
              !effortGlow ||
              isRolesView ||
              reading ||
              Boolean(cardBody) ||
              effortUnsupported ||
              shownEfforts.length === 0
            ) {
              return undefined
            }
            const idx = shownEfforts.findIndex((e) => e.id === (shownDial?.shown ?? ''))
            const rank = effortGlowRank(idx >= 0 ? idx : shownEfforts.length - 1, shownEfforts)
            return rank > 0 ? <EffortAmbientGlow rank={rank} /> : undefined
          })()}
          selects={shownSelects}
          toggles={shownToggles}
          onToggle={(id, on) => {
            if (!shownId) return
            const option = shownSwitchOpts.find((o) => o.id === id)
            if (!option) return
            if (viewingCurrent) curSwitchPicks.pick(option, on)
            else {
              setViewOverrides((all) => {
                const next = { ...(all[shownId] ?? {}), [option.id]: on }
                for (const peerId of peerSpeedOptionIds(option.id)) delete next[peerId]
                return { ...all, [shownId]: next }
              })
            }
          }}
          labels={{
            model: t('controls.model'),
            settings: t('controls.modelSettings'),
            speed: t('controls.speed'),
            quality: t('controls.quality'),
            cost: t('controls.cost'),
            varies: t('controls.varies'),
            moreModels: t('controls.moreModels'),
            searchModels: t('controls.searchModels'),
            noModels:
              firstRead?.error && !shownOptions && shownId
                ? t('agentPicker.readFailed', { agent: nameOf(shownId) })
                : noModels,
            noMatch: t('controls.noModelMatch'),
            choose: t('controls.chooseModel'),
          }}
        />
      </div>
    </AgentMarkHost.Provider>
  )
})

/** Where a model row comes from, as the card head tells it: plan and account, or provider and balance. */
interface RowSource {
  /** Groups rows of one source when the menu picks which to show directly. */
  key: string
  title: string
  detail: string | null
  /** The provider is not running or its key is rejected. */
  warn?: boolean
}

/**
 * Single-line 30px identity head: dot + name + tier + tag on the left; account (or strength columns
 * on hover) on the right. With model providers the list has no headings, so the head tells the
 * source of the pointed row (or the chosen one); while a row is pointed the agent name steps aside,
 * since the rail already marks the agent, so the source fits beside the strength columns.
 */
function UnifiedHead({
  isRoles,
  status,
  tag,
  showCols,
  source,
  aboutRow,
  hasProvider = false,
}: {
  isRoles: boolean
  status: AgentStatus | undefined
  tag: AgentTag | null
  showCols: boolean
  source?: RowSource | undefined
  aboutRow: boolean
  hasProvider?: boolean
}) {
  const { t } = useTranslation('composer')
  const { t: tSession } = useTranslation('session')

  if (isRoles) {
    return (
      <span className="tutti-agent-picker__head-id">
        <span className="tutti-agent-picker__head-name">{tSession('newSession.role.group')}</span>
      </span>
    )
  }
  if (!status) return null

  const row = agentPickerRow(status)
  const need = agentNeed(status)
  const isSignedOut = need === 'sign-in' && !hasProvider
  const subText = isSignedOut
    ? usesModelProviders(status)
      ? tSession('newSession.picker.tag.addProvider')
      : tSession('newSession.picker.notSignedIn')
    : row.tier
  const whoText = isSignedOut ? null : row.account
  const headTagText =
    tag && !isSignedOut && !(hasProvider && need === 'sign-in') ? (tag.compact ?? tag.text) : null

  if (source && !isSignedOut) {
    return (
      <>
        <span className="tutti-agent-picker__head-id" data-source={aboutRow ? 'row' : 'chosen'}>
          {!aboutRow && status.color && (
            <span
              aria-hidden
              className="tutti-agent-picker__head-dot"
              style={{ backgroundColor: `var(--agent-${status.color})` }}
            />
          )}
          {!aboutRow && <span className="tutti-agent-picker__head-name">{status.name}</span>}
          <span className="tutti-agent-picker__head-sub" title={source.title}>
            {source.title}
          </span>
          {source.detail && (
            <span
              className="tutti-agent-picker__head-detail"
              data-warn={source.warn ? '' : undefined}
              title={source.detail}
            >
              {source.detail}
            </span>
          )}
          {!aboutRow && headTagText && tag && (
            <span
              className="tutti-agent-picker__tag"
              data-tone={tag.tone}
              title={tag.title ?? undefined}
            >
              {headTagText}
            </span>
          )}
        </span>
        <span className="tutti-agent-picker__head-end">
          {showCols && (
            <span className="ui-mdpc__cols tutti-agent-picker__cols">
              <span>{t('controls.speed')}</span>
              <span>{t('controls.quality')}</span>
              <span>{t('controls.cost')}</span>
            </span>
          )}
        </span>
      </>
    )
  }

  return (
    <>
      <span className="tutti-agent-picker__head-id">
        {status.color && (
          <span
            aria-hidden
            className="tutti-agent-picker__head-dot"
            style={{ backgroundColor: `var(--agent-${status.color})` }}
          />
        )}
        <span className="tutti-agent-picker__head-name">{status.name}</span>
        {subText && <span className="tutti-agent-picker__head-sub">{subText}</span>}
        {headTagText && tag && (
          <span
            className="tutti-agent-picker__tag"
            data-tone={tag.tone}
            title={tag.title ?? undefined}
          >
            {headTagText}
          </span>
        )}
      </span>
      <span className="tutti-agent-picker__head-end">
        {whoText && (
          <span className="tutti-agent-picker__head-who" title={row.tooltip ?? whoText}>
            {whoText}
          </span>
        )}
        {showCols && (
          <span className="ui-mdpc__cols tutti-agent-picker__cols">
            <span>{t('controls.speed')}</span>
            <span>{t('controls.quality')}</span>
            <span>{t('controls.cost')}</span>
          </span>
        )}
      </span>
    </>
  )
}

interface RailTooltipData {
  key: string
  l1: string
  harness?: string
  l2?: string
  l3?: string
}

/** Left rail of roles (optional) + agent marks, with gliding hover wash, viewed fill, in-use bar, and one gliding tooltip. */
function UnifiedRail({
  railRef,
  open,
  agents,
  viewed,
  current,
  switchLocked,
  lockedAgentId,
  hasRoles,
  activeRoleTitle,
  tags,
  sources,
  hostId,
  onBackToMenu,
  onView,
  onFocusList,
  onManage,
}: {
  railRef: React.RefObject<HTMLDivElement | null>
  open: boolean
  agents: readonly AgentStatus[]
  viewed: RailSlot
  current: AgentId | null
  switchLocked: boolean
  lockedAgentId: AgentId | null
  hasRoles: boolean
  activeRoleTitle: string | null
  tags: ReadonlyMap<AgentId, AgentTag | null>
  sources: ReadonlyMap<AgentId, ReturnType<typeof modelSources>>
  hostId: string | null
  onBackToMenu?: () => void
  onView: (slot: RailSlot) => void
  onFocusList: () => void
  onManage: () => void
}) {
  const { t } = useTranslation('composer')
  const { t: tSession } = useTranslation('session')

  const listRef = useRef<HTMLDivElement>(null)
  const selRef = useRef<HTMLSpanElement>(null)
  const hoverRef = useRef<HTMLSpanElement>(null)
  const barRef = useRef<HTMLSpanElement>(null)
  const tipRef = useRef<HTMLSpanElement>(null)

  const selShownRef = useRef(false)
  const hoverShownRef = useRef(false)
  const barShownRef = useRef(false)
  const tipShownRef = useRef(false)
  const tipTimerRef = useRef(0)

  const [tipData, setTipData] = useState<RailTooltipData | null>(null)
  const [tipVisible, setTipVisible] = useState(false)
  const [tipGlide, setTipGlide] = useState(false)
  const [railFade, setRailFade] = useState<'top' | 'bottom' | 'both' | undefined>(undefined)
  const [prevOpen, setPrevOpen] = useState(open)
  if (prevOpen !== open) {
    setPrevOpen(open)
    if (!open) setTipVisible(false)
  }
  const tipTargetElRef = useRef<HTMLElement | null>(null)

  const syncRailFade = useCallback(() => {
    const el = listRef.current
    if (!el) return
    if (el.scrollHeight - el.clientHeight <= 1) {
      setRailFade(undefined)
      return
    }
    const above = el.scrollTop > 1
    const below = el.scrollTop + el.clientHeight < el.scrollHeight - 1
    setRailFade(above && below ? 'both' : above ? 'top' : below ? 'bottom' : undefined)
  }, [])

  const scrollSlotIntoView = useCallback(
    (btn: HTMLElement) => {
      const container = listRef.current
      if (!container || container.scrollHeight - container.clientHeight <= 1) return
      const pad = 16
      const top = btn.offsetTop
      const bottom = top + btn.offsetHeight
      if (top < container.scrollTop + pad) {
        container.scrollTop = Math.max(0, top - pad)
      } else if (bottom > container.scrollTop + container.clientHeight - pad) {
        container.scrollTop = Math.min(
          container.scrollHeight - container.clientHeight,
          bottom - container.clientHeight + pad,
        )
      }
      syncRailFade()
    },
    [syncRailFade],
  )

  const hideHover = useCallback(() => {
    const el = hoverRef.current
    if (!el) return
    el.style.opacity = '0'
    hoverShownRef.current = false
  }, [])

  const showHover = useCallback((btn: HTMLElement) => {
    const el = hoverRef.current
    if (!el) return
    el.setAttribute('data-glide', String(hoverShownRef.current && !prefersReducedMotion()))
    el.style.transform = `translate(${btn.offsetLeft}px, ${btn.offsetTop}px)`
    el.style.width = `${btn.offsetWidth}px`
    el.style.height = `${btn.offsetHeight}px`
    el.style.opacity = '1'
    hoverShownRef.current = true
  }, [])

  const showTip = useCallback((btn: HTMLElement, data: RailTooltipData) => {
    window.clearTimeout(tipTimerRef.current)
    tipTargetElRef.current = btn
    if (tipShownRef.current) {
      setTipData(data)
      setTipGlide(true)
      setTipVisible(true)
    } else {
      tipTimerRef.current = window.setTimeout(() => {
        tipShownRef.current = true
        setTipData(data)
        setTipGlide(false)
        setTipVisible(true)
      }, 350)
    }
  }, [])

  const hideTip = useCallback(() => {
    window.clearTimeout(tipTimerRef.current)
    tipTimerRef.current = window.setTimeout(() => {
      tipShownRef.current = false
      setTipVisible(false)
    }, 80)
  }, [])

  const dismissTipNow = useCallback(() => {
    window.clearTimeout(tipTimerRef.current)
    tipShownRef.current = false
    setTipVisible(false)
  }, [])

  useEffect(() => () => window.clearTimeout(tipTimerRef.current), [])

  // Keep edge fade masks in sync when the rail resizes (e.g. short window caps popover height).
  useLayoutEffect(() => {
    const el = listRef.current
    if (!el || !open) return
    syncRailFade()
    const observer = new ResizeObserver(() => syncRailFade())
    observer.observe(el)
    return () => observer.disconnect()
  }, [open, hasRoles, agents.length, syncRailFade])

  // Reset transient hover/tooltip and glide-priming flags whenever the menu closes.
  useEffect(() => {
    if (open) return
    window.clearTimeout(tipTimerRef.current)
    selShownRef.current = false
    hoverShownRef.current = false
    barShownRef.current = false
    tipShownRef.current = false
    hideHover()
  }, [open, hideHover])

  // Position gliding viewed-tile fill and keep the viewed slot scrolled into view.
  useLayoutEffect(() => {
    const el = selRef.current
    const container = listRef.current
    if (!el || !container || !open) return
    const btn = container.querySelector<HTMLElement>(`[data-slot-id="${CSS.escape(viewed)}"]`)
    if (!btn) {
      el.style.opacity = '0'
      selShownRef.current = false
      return
    }
    scrollSlotIntoView(btn)
    el.setAttribute('data-glide', String(selShownRef.current && !prefersReducedMotion()))
    el.style.transform = `translate(${btn.offsetLeft}px, ${btn.offsetTop}px)`
    el.style.width = `${btn.offsetWidth}px`
    el.style.height = `${btn.offsetHeight}px`
    el.style.opacity = '1'
    selShownRef.current = true
  }, [open, viewed, hasRoles, agents.length, scrollSlotIntoView])

  // Position gliding in-use blue bar.
  useLayoutEffect(() => {
    const el = barRef.current
    const container = listRef.current
    if (!el || !container || !open) return
    const btn = current
      ? container.querySelector<HTMLElement>(`[data-slot-id="${CSS.escape(current)}"]`)
      : null
    if (!btn) {
      el.style.opacity = '0'
      barShownRef.current = false
      return
    }
    el.setAttribute('data-glide', String(barShownRef.current && !prefersReducedMotion()))
    el.style.transform = `translateY(${btn.offsetTop + (btn.offsetHeight - 14) / 2}px)`
    el.style.opacity = '1'
    barShownRef.current = true
  }, [open, current, hasRoles, agents.length])

  // Position the single gliding rail tooltip beside the hovered slot (flipping right if near left edge).
  useLayoutEffect(() => {
    const tip = tipRef.current
    const rail = railRef.current
    const btn = tipTargetElRef.current
    if (!tip || !rail || !btn || !tipVisible || !open) return
    const railBox = rail.getBoundingClientRect()
    const btnBox = btn.getBoundingClientRect()
    tip.setAttribute('data-side', railBox.left < 276 ? 'right' : 'left')
    tip.setAttribute('data-glide', String(tipGlide && !prefersReducedMotion()))
    const y = btnBox.top - railBox.top + btnBox.height / 2 - tip.offsetHeight / 2
    tip.style.transform = `translateY(${y}px)`
  }, [tipData, tipVisible, tipGlide, open, railRef])

  const enabledSlots = useMemo<RailSlot[]>(() => {
    const list: RailSlot[] = []
    if (hasRoles) list.push(ROLES_SLOT)
    for (const a of agents) {
      if (switchLocked && a.id !== lockedAgentId) continue
      list.push(a.id)
    }
    return list
  }, [hasRoles, agents, switchLocked, lockedAgentId])

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'ArrowRight' || event.key === 'Enter') {
      event.preventDefault()
      onFocusList()
      return
    }
    const step = event.key === 'ArrowDown' ? 1 : event.key === 'ArrowUp' ? -1 : 0
    if (!step || enabledSlots.length === 0) return
    event.preventDefault()
    const at = enabledSlots.indexOf(viewed)
    const start = at < 0 ? 0 : at
    const next = enabledSlots[(start + step + enabledSlots.length) % enabledSlots.length]
    if (!next) return
    onView(next)
    listRef.current
      ?.querySelector<HTMLElement>(`[data-slot-id="${CSS.escape(next)}"]`)
      ?.focus({ preventScroll: true })
  }

  const tooltipForAgent = (status: AgentStatus, disabled: boolean): RailTooltipData => {
    if (disabled) {
      return {
        key: `disabled:${status.id}`,
        l1: status.name,
        ...(status.name !== status.harnessName ? { harness: status.harnessName } : {}),
        l2: t('agentPicker.switchAfterTurn'),
      }
    }
    const row = agentPickerRow(status)
    const need = agentNeed(status)
    const tag = tags.get(status.id) ?? null
    const custom = sources.get(status.id)?.custom
    const signedOut = need === 'sign-in' && !custom && !sources.get(status.id)?.apiProblem
    const l2 =
      custom ??
      (signedOut
        ? usesModelProviders(status)
          ? tSession('newSession.picker.noProvider')
          : tSession('newSession.picker.notSignedIn')
        : [row.tier, row.account].filter(Boolean).join(' · ') || undefined)
    const l3 = !signedOut && tag ? (tag.title ?? tag.text) : undefined
    return {
      key: `agent:${status.id}`,
      l1: status.name,
      ...(status.name !== status.harnessName ? { harness: status.harnessName } : {}),
      ...(l2 ? { l2 } : {}),
      ...(l3 ? { l3 } : {}),
    }
  }

  return (
    <div
      ref={railRef}
      className="tutti-agent-picker__rail"
      onPointerLeave={() => {
        hideHover()
        hideTip()
      }}
    >
      <span
        ref={tipRef}
        className="tutti-agent-picker__rtip"
        role="tooltip"
        aria-hidden={!tipVisible}
        data-shown={tipVisible ? '' : undefined}
        data-side="left"
      >
        {tipData && (
          <>
            <span className="tutti-agent-picker__tip-l1">
              {tipData.l1}
              {tipData.harness && (
                <span className="tutti-agent-picker__tip-harness">{tipData.harness}</span>
              )}
            </span>
            {tipData.l2 && <span className="tutti-agent-picker__tip-l2">{tipData.l2}</span>}
            {tipData.l3 && <span className="tutti-agent-picker__tip-l3">{tipData.l3}</span>}
          </>
        )}
      </span>
      <div
        ref={listRef}
        role="tablist"
        aria-orientation="vertical"
        aria-label={t('agentPicker.agents')}
        className="tutti-agent-picker__agents no-scrollbar"
        data-fade={railFade}
        onKeyDown={onKeyDown}
        onScroll={() => {
          syncRailFade()
          hideHover()
          dismissTipNow()
        }}
        onFocus={(e) => {
          const btn = (e.target as HTMLElement).closest<HTMLElement>('[data-slot-id]')
          if (btn) scrollSlotIntoView(btn)
        }}
        onPointerLeave={hideHover}
      >
        <span ref={hoverRef} className="tutti-agent-picker__rail-hover" aria-hidden="true" />
        <span ref={selRef} className="tutti-agent-picker__rail-sel" aria-hidden="true" />
        <span ref={barRef} className="tutti-agent-picker__rail-bar" aria-hidden="true" />
        {onBackToMenu && (
          <>
            <button
              type="button"
              aria-label={t('mentions.browseFilesBack')}
              title={t('mentions.browseFilesBack')}
              className="kettu-agent-picker__agent"
              onPointerEnter={(e) => {
                if (e.pointerType !== 'mouse') return
                showHover(e.currentTarget)
                showTip(e.currentTarget, {
                  key: '__back_to_at__',
                  l1: t('mentions.browseFilesBack'),
                })
              }}
              onClick={() => {
                hideHover()
                onBackToMenu()
              }}
            >
              <Glyph icon={ArrowLeft01Icon} size={16} />
            </button>
            <span className="kettu-agent-picker__rail-sep" aria-hidden="true" />
          </>
        )}
        {hasRoles && (
          <>
            <button
              type="button"
              role="tab"
              data-slot-id={ROLES_SLOT}
              aria-selected={viewed === ROLES_SLOT}
              tabIndex={viewed === ROLES_SLOT ? 0 : -1}
              aria-label={tSession('newSession.role.group')}
              className="tutti-agent-picker__agent"
              onPointerEnter={(e) => {
                if (e.pointerType !== 'mouse') return
                if (viewed !== ROLES_SLOT) showHover(e.currentTarget)
                else hideHover()
                showTip(e.currentTarget, {
                  key: ROLES_SLOT,
                  l1: tSession('newSession.role.group'),
                  ...(activeRoleTitle
                    ? { l2: t('agentPicker.roleActiveTooltip', { role: activeRoleTitle }) }
                    : {}),
                })
              }}
              onClick={() => {
                hideHover()
                onView(ROLES_SLOT)
              }}
            >
              <Glyph icon={UserStar01Icon} size={18} />
              {activeRoleTitle && (
                <span
                  aria-hidden
                  className="tutti-agent-picker__alert tutti-agent-picker__alert--role"
                />
              )}
            </button>
            <span className="tutti-agent-picker__rail-sep" aria-hidden="true" />
          </>
        )}
        {agents.map((status) => {
          const tag = tags.get(status.id)
          const disabled = switchLocked && status.id !== lockedAgentId
          return (
            <button
              key={status.id}
              type="button"
              role="tab"
              data-slot-id={status.id}
              data-agent={status.id}
              aria-selected={status.id === viewed}
              aria-disabled={disabled ? 'true' : undefined}
              tabIndex={status.id === viewed ? 0 : -1}
              aria-label={status.name}
              data-current={status.id === current ? '' : undefined}
              className="tutti-agent-picker__agent"
              onPointerEnter={(e) => {
                if (e.pointerType !== 'mouse') return
                if (!disabled && status.id !== viewed) showHover(e.currentTarget)
                else hideHover()
                showTip(e.currentTarget, tooltipForAgent(status, disabled))
              }}
              onClick={() => {
                if (disabled) return
                hideHover()
                onView(status.id)
              }}
            >
              <AgentMark agent={status.id} size={18} hostId={hostId} />
              {tag && tag.tone !== 'muted' && (
                <span aria-hidden className="tutti-agent-picker__alert" data-tone={tag.tone} />
              )}
            </button>
          )
        })}
      </div>
      <button
        type="button"
        aria-label={t('agentPicker.manage')}
        className="tutti-agent-picker__agent tutti-agent-picker__manage"
        onPointerEnter={(e) => {
          if (e.pointerType !== 'mouse') return
          hideHover()
          showTip(e.currentTarget, { key: '__manage__', l1: t('agentPicker.manage') })
        }}
        onClick={onManage}
      >
        <SettingsGlyph />
      </button>
    </div>
  )
}
