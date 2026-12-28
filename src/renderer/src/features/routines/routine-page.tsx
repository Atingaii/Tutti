import { otherHosts, useHostsStore, useOtherHost } from '@renderer/stores/hosts'
import {
  applyNewRoutineProjectChange,
  getScopedNewRoutineDraft,
  newRoutineDraftKey,
  newRoutineHostScope,
  resolveInitialNewRoutineForm,
  resolveNewRoutineTargetHost,
  validateNewRoutineSubmission,
  type AgentAvailability,
} from '@shared/routine-new-draft'
// A routine's page, and New routine, which uses the same fields before the routine exists: a bar
// like the screens' heads, the settings cards on the left and its runs on the right.

import { providerViewOf } from '@shared/bound-models'
import type { MenuProviderModel } from '@renderer/features/session/new-session/start-options'
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react'
import {
  Alert02Icon,
  ArrowLeft01Icon,
  ArrowUpRight01Icon,
  Calendar03Icon,
  Copy01Icon,
  MoreHorizontalIcon,
  PauseIcon,
  PlayIcon,
  StopCircleIcon,
} from '@hugeicons/core-free-icons'
import { FollowUpDetails } from './follow-up-details'
import { useTranslation } from 'react-i18next'
import type { Project } from '@shared/agent-host'
import type { WorkflowPermissionMode } from '@shared/permission-modes'
import {
  KEPT_RUN_SESSIONS,
  ROUTINE_NAME_CHARS,
  TIME_LIMITS,
  type KeptRunSessions,
  type PermissionScope,
  type RoutineChanges,
  type RoutineOption,
  type ReportMode,
  isReportMode,
  type RoutineView,
  type Schedule,
  type TimeLimitMinutes,
} from '@shared/routines'
import type { ScheduleProblem } from '@shared/schedule'
import type { AgentId } from '@shared/thread'
import { backTo } from '@renderer/app/history'
import { Dropdown, Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import { AgentMark } from '@renderer/components/agents/agent-mark'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@renderer/components/ui/alert-dialog'
import { Tooltip, TooltipContent, TooltipTrigger } from '@renderer/components/ui/tooltip'
import { isEditable } from '@renderer/features/artifacts/keys'
import { AgentMenu } from '@renderer/features/session/new-session/agent-menu'
import { ProjectMenu } from '@renderer/features/session/new-session/project-menu'
import { useCornered } from '@renderer/features/shell/corner'
import { CornerControlsSpace } from '@renderer/features/shell/top-bar'
import {
  readHostDefaultAgent,
  resolveHostDefaultAgent,
} from '@renderer/features/session/new-session/default-agent'
import { canStart, startValues } from '@renderer/features/session/new-session/start-options'
import { TurnDots } from '@renderer/features/session/turn-dots'
import { AwayContent, WindowHostAway } from '@renderer/features/shell/window-host-away'
import { basename } from '@renderer/lib/format'
import { botHost, errorMessage, routineHost } from '@renderer/lib/host'
import { hostOfPath, hostPath } from '@renderer/lib/host-paths'
import { hostPlatform } from '@renderer/lib/platform'
import { grantLevelForTarget } from '@shared/bot-grants'
import BotTarget from './bot-target'
import { useNow } from '@renderer/lib/use-now'
import { cn } from '@renderer/lib/utils'
import {
  optionsOn,
  picksOf,
  useAgentOptionsStore,
  type OptionValues,
} from '@renderer/stores/agent-options'
import { agentName, agentsOn, useAgentsStore, type AgentsStore } from '@renderer/stores/agents'
import { sortedBots, useBotsStore } from '@renderer/stores/bots'
import { useHostDefaultAgent } from '@renderer/stores/host-scope'
import { useProjectsStore } from '@renderer/stores/projects'
import {
  clearNewRoutineDraft,
  clearRoutineEditingDraft,
  hostTimeZoneOf,
  loadRoutinePage,
  routinesRead,
  setNewRoutineDraft,
  setRoutineEditingDraft,
  useRoutinesStore,
} from '@renderer/stores/routines'
import { useSessionsStore } from '@renderer/stores/sessions'
import {
  openRoutine,
  openRoutines,
  returnedTo,
  useViewStore,
  type RoutinesSectionView,
} from '@renderer/stores/view'
import {
  windowHost as getWindowHost,
  useWindowHost,
  useHostAway,
} from '@renderer/stores/window-host'
import { duplicateRoutine, openActiveRun } from './actions'
import { DeleteRoutineDialog } from './delete-routine-dialog'
import { routineExample, type RoutineExampleId } from './examples'
import { Head, Notice, Row, Select, SettingsStyles, Toggle } from './kit'
import {
  firstRunHint,
  minutesLabel,
  optionValues,
  pauseNotice,
  routineOptions,
  routineState,
  stateText,
  type RoutineDuplicateDraft,
} from './model'
import { PermissionField } from './permission-field'
import { PromptField } from './prompt-field'
import { routineMenu } from './menu-items'
import { RunAnnouncements, RunHistory, RunsCard, RunsEmpty } from './run-history'
import { RunningBadge } from './run-mark'
import { ScheduleField } from './schedule-field'

/** 最多记住多少个例程详情/新建页的滚动位置。 */
const REMEMBERED_SCROLL = 30
const routineScroll = new Map<string, number>()

function rememberRoutineScroll(key: string, top: number): void {
  routineScroll.delete(key)
  routineScroll.set(key, top)
  if (routineScroll.size > REMEMBERED_SCROLL) {
    routineScroll.delete(routineScroll.keys().next().value!)
  }
}

export default function RoutinePage({
  routineId,
  example,
  duplicate = null,
  botId = null,
}: {
  routineId: string | null
  /** New routine's example to start from, when it opened from one. */
  example: RoutineExampleId | null
  /** Prefilled draft when duplicating an existing routine. */
  duplicate?: RoutineDuplicateDraft | null
  /** The Bot New routine starts named, when it opened from that Bot's settings. */
  botId?: string | null
}) {
  const filter = useWindowHost()
  const scope = filter.kind === 'one' ? (filter.hostId ?? 'local') : 'all'
  return routineId === null ? (
    <NewRoutine
      key={JSON.stringify([scope, example, duplicate?.sourceId, botId])}
      example={example}
      duplicate={duplicate}
      bot={botId}
    />
  ) : (
    <ExistingRoutine routineId={routineId} />
  )
}

function ExistingRoutine({ routineId }: { routineId: string }) {
  const { t } = useTranslation('routines')
  const routine = useRoutinesStore((s) => s.byId[routineId])
  // Until every host's routines are read, a routine of one not read yet is not known to be gone.
  const loaded = useRoutinesStore(
    (s) => s.loaded && Object.values(s.others).every((other) => other.loaded),
  )
  const loadError = useRoutinesStore((s) => s.error)
  const unseen = routine ? routine.unseen.ended + routine.unseen.failed : 0

  useBackOnEscape()
  useEffect(() => {
    loadRoutinePage(routineId)
  }, [routineId])
  // Showing the page counts its ended runs as seen, as new ones end while it shows.
  useEffect(() => {
    if (unseen === 0) return
    useRoutinesStore
      .getState()
      .markSeen(routineId)
      .catch((failure: unknown) => {
        console.warn(`Could not mark the routine's runs seen: ${errorMessage(failure)}`)
      })
  }, [routineId, unseen])

  if (!routine) {
    return (
      <RoutineShell bar={null}>
        {loaded ? (
          <div className="k-routine__missing">
            <span>{loadError ? t('page.loadFailed') : t('routine.deleted')}</span>
            <Button size="md" variant="secondary" onClick={leaveRoutine}>
              {t('routine.backToRoutines')}
            </Button>
          </div>
        ) : (
          <div aria-hidden className="k-routine__grid">
            <div className="k-routine__form">
              <Head title=" " />
              <div className="ui-sg-card" style={{ height: 240 }} />
            </div>
            <div className="ui-sg-card k-runs" style={{ height: 160 }} />
          </div>
        )}
      </RoutineShell>
    )
  }

  return <RoutineBody key={routine.id} routine={routine} />
}

function RoutineBody({ routine }: { routine: RoutineView }) {
  const { t } = useTranslation('routines')
  const hostId = routineHost(routine.id)
  const target = useBotTarget(routine.botId ?? null, hostId, routine.projectPath)
  const hostTimeZone = useRoutinesStore((s) => hostTimeZoneOf(s, hostId))
  const away = useHostAway(hostId) !== null
  const read = useRoutinesStore((s) => routinesRead(s, hostId).read)
  const [error, setError] = useState<string | null>(null)
  const [deleting, setDeleting] = useState(false)
  const [stoppingRunId, setStoppingRunId] = useState<string | null>(null)
  const [openingRun, setOpeningRun] = useState(false)
  const [initialDraft] = useState(
    () => useRoutinesStore.getState().editingDrafts[routine.id] ?? null,
  )
  const [name, setName] = useState(initialDraft?.name ?? routine.name)
  const [promptDraft, setPromptDraft] = useState<string | null>(() =>
    initialDraft && initialDraft.prompt !== routine.prompt ? initialDraft.prompt : null,
  )
  const prompt = promptDraft ?? routine.prompt
  // A lower number of kept run sessions that would remove some, until it is confirmed.
  const [trimming, setTrimming] = useState<KeptRunSessions | null>(null)
  const nameCancelled = useRef(false)

  // 同步尚未失焦保存的临时名称或提示词，切去其他会话再切回时不丢失未提交编辑。
  useEffect(() => {
    if (name === routine.name && prompt === routine.prompt) {
      clearRoutineEditingDraft(routine.id)
    } else {
      setRoutineEditingDraft(routine.id, { name, prompt })
    }
  }, [routine.id, routine.name, routine.prompt, name, prompt])

  const save = (changes: RoutineChanges) => {
    setError(null)
    useRoutinesStore
      .getState()
      .update(routine.id, changes)
      .catch((failure: unknown) => setError(errorMessage(failure)))
  }

  const saveName = () => {
    if (nameCancelled.current) {
      nameCancelled.current = false
      setName(routine.name)
      return
    }
    const next = name.trim()
    if (!next || next === routine.name) {
      setName(routine.name)
      return
    }
    setError(null)
    useRoutinesStore
      .getState()
      .update(routine.id, { name: next })
      .then((view) => {
        setName(view.name)
        if (prompt === routine.prompt) clearRoutineEditingDraft(routine.id)
      })
      .catch((failure: unknown) => {
        setName(routine.name)
        setError(errorMessage(failure))
      })
  }

  const savePrompt = () => {
    if (!prompt.trim()) {
      setPromptDraft(null)
      return
    }
    if (prompt === routine.prompt) {
      setPromptDraft(null)
      return
    }
    setError(null)
    useRoutinesStore
      .getState()
      .update(routine.id, { prompt })
      .then(() => {
        setPromptDraft(null)
        if (name === routine.name) clearRoutineEditingDraft(routine.id)
      })
      .catch((failure: unknown) => {
        setPromptDraft(null)
        setError(errorMessage(failure))
      })
  }

  const revertPrompt = (previousValue: string) => {
    setPromptDraft(null)
    if (name === routine.name) clearRoutineEditingDraft(routine.id)
    if (previousValue === routine.prompt) return
    setError(null)
    useRoutinesStore
      .getState()
      .update(routine.id, { prompt: previousValue })
      .catch((failure: unknown) => {
        setError(errorMessage(failure))
      })
  }

  const saveKept = (keptRunSessions: KeptRunSessions) => {
    if (keptRunSessions < routine.sessions) setTrimming(keptRunSessions)
    else save({ keptRunSessions })
  }

  const activeRun = routine.activeRun
  const stopping = !!activeRun && stoppingRunId === activeRun.id

  const launching = useRef(false)
  const [launchPending, setLaunchPending] = useState(false)
  const runNow = () => {
    if (routine.followUp || activeRun || away || launching.current) return
    launching.current = true
    setLaunchPending(true)
    setError(null)
    useRoutinesStore
      .getState()
      .runNow(routine.id)
      .catch((failure: unknown) => setError(errorMessage(failure)))
      .finally(() => {
        launching.current = false
        setLaunchPending(false)
      })
  }

  const openRun = () => {
    if (!activeRun?.sessionId || openingRun) return
    setError(null)
    setOpeningRun(true)
    openActiveRun(routine)
      .catch((failure: unknown) => setError(errorMessage(failure)))
      .finally(() => setOpeningRun(false))
  }

  const stopRun = () => {
    if (!activeRun || stopping) return
    setError(null)
    setStoppingRunId(activeRun.id)
    useRoutinesStore
      .getState()
      .cancelRun(routine.id, activeRun.id)
      .catch((failure: unknown) => {
        setStoppingRunId(null)
        setError(errorMessage(failure))
      })
  }

  const duplicate = () => {
    duplicateRoutine(routine)
  }

  const state = routineState(routine)
  const now = useNow()

  const notices: ReactNode[] = []
  if (state.kind === 'waiting') {
    notices.push(
      <Notice
        key="waiting"
        tone="amber"
        mark={<span data-kettu-slot="status-dot" className="k-rs__dot" />}
        title={t('routine.waitingTitle')}
        action={
          routine.activeRun?.sessionId && (
            <Button size="md" variant="secondary" onClick={openRun}>
              {t('routine.openRun')}
            </Button>
          )
        }
      >
        {t('routine.waitingDescription')}
      </Notice>,
    )
  }
  if (state.kind === 'paused' && state.pause) {
    notices.push(
      <Notice
        key="paused"
        tone="amber"
        mark={<Icon icon={PauseIcon} size={16} />}
        title={t('pause.title', { agent: agentName(state.pause.agentId, hostId) })}
      >
        {pauseNotice(state.pause, now, hostId)}
      </Notice>,
    )
  }
  if (error) {
    notices.push(
      <Notice key="error" tone="red" mark={<Icon icon={Alert02Icon} size={16} />}>
        {error}
      </Notice>,
    )
  }

  return (
    <RoutineShell
      scrollKey={routine.id}
      currentView={{ kind: 'routine', routineId: routine.id }}
      bar={
        <>
          <span inert={away} className={cn('k-routine__title', away && 'opacity-50')}>
            <RoutineMark agent={routine.agentId} hostId={hostId} />
            <input
              className="k-routine__name"
              value={name}
              maxLength={ROUTINE_NAME_CHARS}
              aria-label={t('routine.name')}
              title={t('routine.rename')}
              autoComplete="off"
              spellCheck={false}
              onChange={(event) => setName(event.target.value)}
              onBlur={saveName}
              onKeyDown={(event) => {
                if (event.key === 'Enter' && !event.nativeEvent.isComposing) {
                  event.preventDefault()
                  event.currentTarget.blur()
                } else if (event.key === 'Escape') {
                  event.preventDefault()
                  nameCancelled.current = true
                  event.currentTarget.blur()
                }
              }}
            />
          </span>
          <span
            className="k-routine__state"
            data-tone={state.kind === 'waiting' ? 'amber' : undefined}
          >
            {state.kind === 'running' ? (
              <RunningBadge status={state.status} since={state.since} />
            ) : (
              <>
                {state.kind === 'waiting' && (
                  <span
                    aria-hidden
                    data-kettu-slot="status-dot"
                    data-status="waiting"
                    className="k-rs__dot"
                  />
                )}
                <span>{stateText(routine, now)}</span>
              </>
            )}
          </span>
          <span inert={away} className={cn('k-routine__acts', away && 'opacity-50')}>
            {activeRun ? (
              <>
                {(activeRun.status !== 'queued' || activeRun.sessionId) && (
                  <Button
                    size="md"
                    variant="secondary"
                    iconRight={<Icon icon={ArrowUpRight01Icon} size={14} />}
                    disabled={!activeRun.sessionId || openingRun}
                    onClick={openRun}
                  >
                    {t('routine.viewRunningSession')}
                  </Button>
                )}
                <Button
                  size="md"
                  variant="secondary"
                  className="k-routine-stop"
                  icon={
                    stopping ? (
                      <TurnDots phase="working" className="text-current" />
                    ) : (
                      <Icon icon={StopCircleIcon} size={14} />
                    )
                  }
                  disabled={stopping}
                  onClick={stopRun}
                >
                  {t(stopping ? 'routine.stoppingRun' : 'routine.stopRun')}
                </Button>
              </>
            ) : !routine.followUp ? (
              <Button
                size="md"
                variant="secondary"
                icon={<Icon icon={PlayIcon} size={14} />}
                disabled={away || launchPending}
                onClick={runNow}
              >
                {t('routine.runNow')}
              </Button>
            ) : null}
            {!routine.followUp && (
              <Button
                size="md"
                variant="secondary"
                icon={<Icon icon={Copy01Icon} size={14} />}
                onClick={duplicate}
              >
                {t('routine.duplicate')}
              </Button>
            )}
            <Toggle
              on={routine.enabled}
              label={t(routine.enabled ? 'page.switchOff' : 'page.switchOn', {
                name: routine.name,
              })}
              onChange={(enabled) => save({ enabled })}
            />
            <Dropdown
              align="end"
              items={routineMenu(routine, t, {
                onDuplicate: duplicate,
                onDelete: () => setDeleting(true),
              })}
              trigger={({ open, toggle }) => (
                <button
                  type="button"
                  className="ui-as-icon-btn"
                  aria-label={t('routine.more')}
                  title={t('routine.more')}
                  aria-haspopup="menu"
                  aria-expanded={open}
                  onClick={toggle}
                >
                  <Icon icon={MoreHorizontalIcon} size={16} />
                </button>
              )}
            />
          </span>
        </>
      }
    >
      <RunAnnouncements />
      {away && <WindowHostAway hostId={hostId} read={read} />}
      {notices}
      <AwayContent away={away}>
        <div className="k-routine__grid">
          {routine.followUp ? (
            <div>
              <Head title={t('followUp.title')} />
              <div className="ui-sg-card">
                <FollowUpDetails
                  binding={routine.followUp}
                  schedule={routine.trigger.schedule}
                  showPurpose
                />
                <Row title={t('followUp.report')}>
                  <Select<ReportMode>
                    label={t('followUp.report')}
                    value={routine.reportMode ?? 'changes'}
                    options={(['changes', 'always', 'errors', 'never'] as const).map((value) => ({
                      value,
                      label: t(`followUp.${value}`),
                    }))}
                    onChange={(reportMode) => save({ reportMode })}
                  />
                </Row>
              </div>
              <Head title={t('routine.schedule')} />
              <ScheduleField
                schedule={routine.trigger.schedule}
                saved={routine.trigger.schedule}
                done={routine.state === 'done'}
                followUpKind={routine.followUp.kind}
                {...(hostTimeZone ? { timeZone: hostTimeZone } : {})}
                onSchedule={(schedule) => save({ trigger: { kind: 'schedule', schedule } })}
              />
            </div>
          ) : (
            <RoutineFields
              isNew={false}
              hostId={hostId}
              projectHost={hostId}
              prompt={prompt}
              savedPrompt={routine.prompt}
              initialEditingPrompt={initialDraft !== null && initialDraft.prompt !== routine.prompt}
              onPrompt={setPromptDraft}
              onPromptBlur={savePrompt}
              onPromptRevert={revertPrompt}
              projectPath={routine.projectPath}
              noProject={routine.projectPath === null}
              onProject={(projectPath) => save({ projectPath })}
              onProjectError={setError}
              agentId={routine.agentId}
              values={optionValues(routine.options)}
              onChoose={(agentId, model, external) => {
                if (external) {
                  save({ agentId, options: [{ id: 'model', value: external.value }] })
                  return
                }
                const entry = optionsOn(useAgentOptionsStore.getState(), hostId)[agentId]
                const seed =
                  agentId === routine.agentId
                    ? optionValues(routine.options)
                    : { ...(picksOf(useAgentOptionsStore.getState(), hostId, agentId) ?? {}) }
                const modelOption = entry?.config.find((option) => option.category === 'model')
                const next: OptionValues = providerViewOf(seed.model) ? {} : { ...seed }
                if (modelOption) {
                  if (model === null) delete next[modelOption.id]
                  else next[modelOption.id] = model
                }
                save({
                  agentId,
                  options: entry ? routineOptions(entry, next) : optionsFrom(next),
                })
              }}
              onValues={(optionId, value) => {
                const entry = optionsOn(useAgentOptionsStore.getState(), hostId)[routine.agentId]
                const previous = optionValues(routine.options)
                if (providerViewOf(previous.model)) {
                  save({ options: optionsFrom({ ...previous, [optionId]: value }) })
                  return
                }
                if (!entry) return
                save({
                  options: routineOptions(entry, {
                    ...optionValues(routine.options),
                    [optionId]: value,
                  }),
                })
              }}
              timeLimit={routine.timeLimitMinutes}
              onTimeLimit={(timeLimitMinutes) => save({ timeLimitMinutes })}
              kept={routine.keptRunSessions}
              onKept={saveKept}
              scope={routine.scope}
              onScope={(scope) => save({ scope })}
              readRoots={routine.readRoots ?? []}
              onReadRoots={(readRoots) => save({ readRoots })}
              onReadRootsError={setError}
              permissionMode={routine.permissionMode ?? null}
              onPermissionMode={(permissionMode) => save({ permissionMode })}
              allowSubsessions={routine.allowSubsessions === true}
              onAllowSubsessions={(allowSubsessions) => save({ allowSubsessions })}
              target={target}
              botId={routine.botId ?? null}
              onBotId={(botId) => save({ botId })}
              reportMode={routine.reportMode ?? 'always'}
              onReportMode={(reportMode) => save({ reportMode })}
              schedule={routine.trigger.schedule}
              savedSchedule={routine.trigger.schedule}
              done={routine.state === 'done'}
              {...(hostTimeZone ? { timeZone: hostTimeZone } : {})}
              onSchedule={(schedule) => save({ trigger: { kind: 'schedule', schedule } })}
            />
          )}
          <RunHistory
            routine={routine}
            retry={runNow}
            blocked={
              !!routine.followUp ||
              !!activeRun ||
              launchPending ||
              away ||
              prompt !== routine.prompt ||
              name !== routine.name
            }
          />
        </div>
      </AwayContent>

      {deleting && (
        <DeleteRoutineDialog
          routine={routine}
          open
          onOpenChange={(open) => {
            if (!open) setDeleting(false)
          }}
          onDeleted={() => {
            clearRoutineEditingDraft(routine.id)
            openRoutines({ toList: true, restoreScroll: true })
          }}
        />
      )}
      <AlertDialog
        open={trimming !== null}
        onOpenChange={(open) => {
          if (!open) setTrimming(null)
        }}
      >
        {trimming !== null && (
          <AlertDialogContent>
            <AlertDialogHeader>
              <AlertDialogTitle>
                {t('routine.keptConfirmTitle', { count: trimming })}
              </AlertDialogTitle>
              <AlertDialogDescription>
                {t('routine.keptConfirm', { count: routine.sessions - trimming })}
              </AlertDialogDescription>
            </AlertDialogHeader>
            <AlertDialogFooter>
              <AlertDialogCancel>{t('routine.cancel')}</AlertDialogCancel>
              <AlertDialogAction
                variant="destructive"
                onClick={() => {
                  save({ keptRunSessions: trimming })
                  setTrimming(null)
                }}
              >
                {t('routine.keptConfirmAction')}
              </AlertDialogAction>
            </AlertDialogFooter>
          </AlertDialogContent>
        )}
      </AlertDialog>
    </RoutineShell>
  )
}

function NewRoutine({
  example,
  duplicate,
  bot,
}: {
  example: RoutineExampleId | null
  duplicate: RoutineDuplicateDraft | null
  bot: string | null
}) {
  const { t } = useTranslation('routines')
  const windowHost = useWindowHost()
  // The host the window is narrowed to, whose projects and agents the routine takes; with every
  // host shown, the chosen project's.
  const fixedHost = windowHost.kind === 'one' ? windowHost.hostId : undefined
  const draftKey = newRoutineDraftKey({
    fixedHost,
    duplicateSourceId: duplicate?.sourceId,
    botId: bot,
  })
  const [savedDraft] = useState(() => useRoutinesStore.getState().newDrafts[draftKey])
  const hostScope = newRoutineHostScope(fixedHost)
  const [copy] = useState(() => duplicate)
  const [initial] = useState(() => {
    const seed = example ? routineExample(example) : null
    const view = useViewStore.getState()
    const shown =
      view.main.kind === 'session'
        ? useSessionsStore.getState().byId[view.main.sessionId]
        : undefined
    const knownProjectPaths = new Set(
      useProjectsStore.getState().projects.map((project) => project.path),
    )
    const agentsState = useAgentsStore.getState()
    return resolveInitialNewRoutineForm({
      fixedHost,
      savedDraft: getScopedNewRoutineDraft(
        useRoutinesStore.getState().newDrafts,
        draftKey,
        hostScope,
      ),
      seed,
      copy: duplicate,
      bot,
      preferredProjectPaths: [shown && !shown.scratch ? shown.projectPath : null, view.projectPath],
      knownProjectPaths,
      resolveDefaultAgent: (targetHost) => readHostDefaultAgent(targetHost, agentsState),
      resolveInitialValues: initialValues,
      checkAgentAvailability: (candidateAgent, targetHost) =>
        checkHostAgentAvailability(agentsState, candidateAgent, targetHost),
      resolveBotHome,
      isHostKnown: isKnownRemoteHost,
      hostOfPath,
    })
  })
  const [name, setName] = useState(initial.form.name)
  const [prompt, setPrompt] = useState(initial.form.prompt)
  const [creating, setCreating] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const nameField = useRef<HTMLInputElement>(null)
  const promptField = useRef<HTMLTextAreaElement>(null)
  const discardingRef = useRef(false)
  const [userPickedAgent, setUserPickedAgent] = useState(initial.form.userPickedAgent)
  const [projectPath, setProjectPath] = useState<string | null>(initial.form.projectPath)
  const [projectChosen, setProjectChosen] = useState(initial.form.projectChosen)
  const [botId, setBotId] = useState<string | null>(initial.form.botId)
  const [assignedHost, setAssignedHost] = useState(initial.form.hostId)
  const fallbackHost =
    fixedHost !== undefined
      ? fixedHost
      : copy && (copy.hostId === null || isKnownRemoteHost(copy.hostId))
        ? copy.hostId
        : null
  const defaultHostId = botId ? assignedHost : fallbackHost
  const { hostId, projectHostMismatch } = resolveNewRoutineTargetHost({
    fixedHost,
    projectPath,
    defaultHostId,
    hostOfPath,
  })
  const target = useBotTarget(botId, hostId, projectPath)
  const away = useHostAway(hostId) !== null
  const hostKnown = useHostsStore(
    (s) => hostId === null || s.status === null || otherHosts(s).some((h) => h.id === hostId),
  )
  const hostDefault = useHostDefaultAgent(hostId)
  const resolvedDefaultAgent = useAgentsStore((s) =>
    resolveHostDefaultAgent(hostId, s, hostDefault),
  )
  const [agentId, setAgentId] = useState<AgentId | null>(initial.form.agentId)
  const [values, setValues] = useState<OptionValues>(initial.form.values)
  const agentAvailability = useAgentsStore((s) =>
    agentId === null ? true : checkHostAgentAvailability(s, agentId, hostId),
  )
  if (agentId !== null && agentAvailability === false) {
    const nextAgent = resolvedDefaultAgent === agentId ? null : resolvedDefaultAgent
    setUserPickedAgent(false)
    setAgentId(nextAgent)
    setValues(initialValues(nextAgent, hostId))
  } else if (!userPickedAgent && agentId === null && resolvedDefaultAgent !== null) {
    setAgentId(resolvedDefaultAgent)
    setValues(initialValues(resolvedDefaultAgent, hostId))
  }
  const [timeLimit, setTimeLimit] = useState<TimeLimitMinutes>(initial.form.timeLimit)
  const [kept, setKept] = useState<KeptRunSessions>(initial.form.kept)
  const [scope, setScope] = useState<PermissionScope>(initial.form.scope)
  const [readRoots, setReadRoots] = useState<string[]>(initial.form.readRoots)
  const [permissionMode, setPermissionMode] = useState<WorkflowPermissionMode | null>(
    initial.form.permissionMode,
  )
  const [allowSubsessions, setAllowSubsessions] = useState(initial.form.allowSubsessions)
  const [schedule, setSchedule] = useState<Schedule>(initial.form.schedule)

  const [reportMode, setReportMode] = useState<ReportMode>(() =>
    initial.form.botId
      ? ((initial.restored ? savedDraft?.reportMode : copy?.draft.reportMode) ?? 'always')
      : 'always',
  )
  const [scheduleProblem, setScheduleProblem] = useState<ScheduleProblem | null>(null)
  const now = useNow()

  // 持续同步未提交的新建例程表单草稿，切去其他会话再返回时保留已填内容。
  useEffect(() => {
    if (discardingRef.current) return
    setNewRoutineDraft({
      key: draftKey,
      hostScope,
      hostId,
      name,
      prompt,
      projectPath,
      projectChosen,
      agentId,
      userPickedAgent,
      values,
      timeLimit,
      kept,
      scope,
      readRoots,
      permissionMode,
      allowSubsessions,
      botId,
      reportMode,
      schedule,
    })
  }, [
    draftKey,
    hostScope,
    hostId,
    userPickedAgent,
    name,
    prompt,
    projectPath,
    projectChosen,
    agentId,
    values,
    timeLimit,
    kept,
    scope,
    readRoots,
    permissionMode,
    allowSubsessions,
    botId,
    reportMode,
    schedule,
  ])

  useBackOnEscape()
  useEffect(() => {
    if (copy) {
      const input = nameField.current
      if (!input) return
      input.focus()
      input.select()
      return
    }
    const field = promptField.current
    if (!field) return
    field.focus()
    field.setSelectionRange(field.value.length, field.value.length)
  }, [copy])

  function missingField() {
    if (away || !hostKnown || projectHostMismatch) return t('routine.createHostAway')
    if (target.unavailable)
      return target.bot ? t('routine.botTargetUnavailable') : t('page.botUnavailable')
    if (!prompt.trim()) return t('routine.createMissingPrompt')
    if (!projectChosen) return botId ? t('routine.chooseTarget') : t('routine.createMissingProject')
    if (!agentId) return t('routine.createMissingAgent')
    if (scheduleProblem) return t('routine.createMissingSchedule')
    return null
  }
  const missing = missingField()

  const create = async () => {
    if (missing || !agentId || creating) return
    const liveWindowHost = getWindowHost()
    const liveFixedHost = liveWindowHost.kind === 'one' ? liveWindowHost.hostId : undefined
    const agentsState = useAgentsStore.getState()
    const validation = validateNewRoutineSubmission({
      fixedHost,
      liveFixedHost,
      projectPath,
      projectChosen,
      agentId,
      botId,
      readRoots,
      defaultHostId,
      checkAgentAvailability: (candidateAgent, targetHost) =>
        checkHostAgentAvailability(agentsState, candidateAgent, targetHost),
      resolveBotHome,
      isHostKnown: isKnownRemoteHost,
      hostOfPath,
    })
    if (!validation.ok) {
      if (
        validation.reason === 'project_host_mismatch' ||
        validation.reason === 'missing_project'
      ) {
        setError(t('routine.createMissingProject'))
      } else if (
        validation.reason === 'agent_not_on_host' ||
        validation.reason === 'missing_agent'
      ) {
        setError(t('routine.createMissingAgent'))
      } else setError(t('routine.createHostAway'))
      return
    }
    if (validation.hostId !== hostId || liveFixedHost !== fixedHost) {
      setError(t('routine.createHostAway'))
      return
    }
    setCreating(true)
    setError(null)
    try {
      const entry = optionsOn(useAgentOptionsStore.getState(), hostId)[agentId]
      const routine = await useRoutinesStore.getState().create(
        {
          name: name.trim(),
          prompt,
          agentId,
          projectPath,
          ...(readRoots.length > 0 ? { readRoots } : {}),
          options:
            entry && !providerViewOf(values.model)
              ? routineOptions(entry, values)
              : optionsFrom(values),
          trigger: { kind: 'schedule', schedule },
          scope,
          ...(permissionMode !== null ? { permissionMode } : {}),
          ...(allowSubsessions ? { allowSubsessions: true } : {}),
          ...(botId ? { botId, reportMode } : {}),
          timeLimitMinutes: timeLimit,
          keptRunSessions: kept,
        },
        hostId,
      )
      discardingRef.current = true
      clearNewRoutineDraft(draftKey)
      openRoutine(routine.id, { replace: true })
    } catch (failure) {
      setError(errorMessage(failure))
    } finally {
      setCreating(false)
    }
  }

  const cancelNew = () => {
    discardingRef.current = true
    clearNewRoutineDraft(draftKey)
    openRoutines({ toList: true, restoreScroll: true })
  }

  return (
    <RoutineShell
      scrollKey={draftKey}
      currentView={{
        kind: 'routine',
        routineId: null,
        ...(example ? { example } : {}),
        ...(duplicate ? { duplicate } : {}),
        ...(bot ? { botId: bot } : {}),
      }}
      bar={
        <>
          <span className="k-routine__title">
            <RoutineMark agent={agentId} hostId={hostId} />
            <input
              ref={nameField}
              className="k-routine__name"
              value={name}
              maxLength={ROUTINE_NAME_CHARS}
              placeholder={t('routine.untitled')}
              aria-label={t('routine.name')}
              autoComplete="off"
              spellCheck={false}
              onChange={(event) => setName(event.target.value)}
            />
          </span>
          <span className="k-routine__state">
            <span>{t('routine.notSaved')}</span>
          </span>
          <span className="k-routine__acts">
            <Button size="md" variant="secondary" onClick={cancelNew}>
              {t('routine.cancel')}
            </Button>
            {/* Says what is missing; once nothing is, the button needs no words of its own. */}
            <Tooltip disabled={!missing}>
              <TooltipTrigger render={<span className="inline-flex" />}>
                <Button
                  size="md"
                  disabled={!!missing || creating}
                  loading={creating}
                  onClick={() => void create()}
                >
                  {t('routine.create')}
                </Button>
              </TooltipTrigger>
              <TooltipContent side="bottom" align="end">
                {missing}
              </TooltipContent>
            </Tooltip>
          </span>
        </>
      }
    >
      {away && <WindowHostAway hostId={hostId} read />}
      {error && (
        <Notice tone="red" mark={<Icon icon={Alert02Icon} size={16} />}>
          {error}
        </Notice>
      )}
      <AwayContent away={away && fixedHost !== undefined}>
        <div className="k-routine__grid">
          <RoutineFields
            isNew
            hostId={hostId}
            projectHost={fixedHost}
            prompt={prompt}
            onPrompt={setPrompt}
            promptField={promptField}
            projectPath={projectPath}
            noProject={projectChosen && projectPath === null}
            onProject={(path) => {
              const next = applyNewRoutineProjectChange({
                current: {
                  hostId,
                  agentId,
                  userPickedAgent,
                  values,
                  readRoots,
                  botId,
                },
                fixedHost,
                defaultHostId,
                nextProjectPath: path,
                resolveDefaultAgent: (on) => readHostDefaultAgent(on, useAgentsStore.getState()),
                resolveInitialValues: initialValues,
                isHostKnown: isKnownRemoteHost,
                hostOfPath,
              })
              if (!next) return
              setProjectPath(next.projectPath)
              setProjectChosen(next.projectChosen)
              if (next.hostId !== hostId) {
                setUserPickedAgent(next.userPickedAgent)
                setAgentId(next.agentId)
                setValues(next.values)
                setReadRoots(next.readRoots)
                setBotId(next.botId)
                setReportMode('always')
              }
            }}
            onProjectError={setError}
            agentId={agentId}
            values={values}
            onChoose={(id, model, external) => {
              setUserPickedAgent(true)
              setAgentId(id)
              if (external) {
                setValues({ model: external.value })
                return
              }
              const entry = optionsOn(useAgentOptionsStore.getState(), hostId)[id]
              const next =
                id === agentId && !providerViewOf(values.model)
                  ? { ...values }
                  : { ...(picksOf(useAgentOptionsStore.getState(), hostId, id) ?? {}) }
              const modelOption = entry?.config.find((option) => option.category === 'model')
              if (modelOption) {
                if (model === null) delete next[modelOption.id]
                else next[modelOption.id] = model
              }
              setValues(entry ? startValues(entry, next) : next)
            }}
            onValues={(optionId, value) =>
              setValues((current) => ({ ...current, [optionId]: value }))
            }
            timeLimit={timeLimit}
            onTimeLimit={setTimeLimit}
            kept={kept}
            onKept={setKept}
            scope={scope}
            onScope={setScope}
            readRoots={readRoots}
            onReadRoots={setReadRoots}
            onReadRootsError={setError}
            permissionMode={permissionMode}
            onPermissionMode={setPermissionMode}
            allowSubsessions={allowSubsessions}
            onAllowSubsessions={setAllowSubsessions}
            target={target}
            botId={botId}
            onBotId={(id) => {
              if (id && resolveBotHome(id) !== hostId) return
              setBotId(id)
              setAssignedHost(hostId)
              if (id && projectPath === null) setProjectChosen(true)
              if (!id && projectPath === null && fallbackHost !== hostId) {
                setProjectChosen(false)
                setUserPickedAgent(false)
                setAgentId(null)
                setValues({})
                setReadRoots([])
              }
            }}
            reportMode={reportMode}
            onReportMode={setReportMode}
            schedule={schedule}
            savedSchedule={null}
            onSchedule={setSchedule}
            onScheduleProblem={setScheduleProblem}
          />
          <RunsCard>
            <RunsEmpty hint={firstRunHint(schedule, now)} />
          </RunsCard>
        </div>
      </AwayContent>
    </RoutineShell>
  )
}

/** The page: its bar with Back, then the body under it. */
function RoutineShell({
  bar,
  children,
  scrollKey,
  currentView,
}: {
  bar: ReactNode
  children: ReactNode
  scrollKey?: string
  currentView?: RoutinesSectionView
}) {
  const { t } = useTranslation('routines')
  // The corner's controls sit where Back would.
  const cornered = useCornered()
  const scroller = useRef<HTMLDivElement>(null)

  useLayoutEffect(() => {
    const view = scroller.current
    if (!view || !scrollKey || !currentView) return
    const saved = returnedTo(currentView) ? (routineScroll.get(scrollKey) ?? 0) : 0
    view.scrollTo({ top: saved })
    // 仅在切换例程或重新挂载时恢复滚动位置。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [scrollKey])

  return (
    <div
      ref={scroller}
      className="k-scroll"
      onScroll={(event) => {
        if (scrollKey) rememberRoutineScroll(scrollKey, event.currentTarget.scrollTop)
      }}
    >
      <SettingsStyles />
      <div className="k-routine">
        <header className="k-routine__bar app-region-drag" data-cornered={cornered || undefined}>
          {cornered && <CornerControlsSpace />}
          <button type="button" className="k-back" onClick={leaveRoutine}>
            <Icon icon={ArrowLeft01Icon} size={15} />
            {t('routine.back')}
          </button>
          {bar}
        </header>
        <div className="k-routine__body">{children}</div>
      </div>
    </div>
  )
}

/** The routine's agent before its name, or a calendar before New routine has an agent. */
function RoutineMark({ agent, hostId }: { agent: AgentId | null; hostId: string | null }) {
  return agent ? (
    <AgentMark agent={agent} size={18} hostId={hostId} />
  ) : (
    <Icon icon={Calendar03Icon} size={16} />
  )
}

function RoutineFields({
  isNew,
  hostId,
  projectHost,
  prompt,
  savedPrompt,
  initialEditingPrompt = false,
  onPrompt,
  onPromptBlur,
  onPromptRevert,
  promptField,
  projectPath,
  noProject,
  onProject,
  onProjectError,
  agentId,
  values,
  onChoose,
  onValues,
  timeLimit,
  onTimeLimit,
  kept,
  onKept,
  scope,
  onScope,
  readRoots,
  onReadRoots,
  onReadRootsError,
  permissionMode,
  onPermissionMode,
  allowSubsessions,
  onAllowSubsessions,
  target,
  botId,
  onBotId,
  reportMode,
  onReportMode,
  schedule,
  savedSchedule,
  done = false,
  timeZone,
  onSchedule,
  onScheduleProblem,
}: {
  /** Whether the form belongs to New routine (prompt starts in edit mode). */
  isNew: boolean
  /** The host the routine is on, whose agents it runs, null being this computer. */
  hostId: string | null
  /** The host whose projects the menu lists; undefined lists every host's. */
  projectHost: string | null | undefined
  prompt: string
  savedPrompt?: string
  initialEditingPrompt?: boolean
  onPrompt: (prompt: string) => void
  onPromptBlur?: () => void
  onPromptRevert?: (previousValue: string) => void
  promptField?: RefObject<HTMLTextAreaElement | null>
  projectPath: string | null
  /** Whether the project row says No project now. */
  noProject: boolean
  onProject: (projectPath: string | null) => void
  onProjectError: (message: string | null) => void
  agentId: AgentId | null
  values: OptionValues
  onChoose: (agentId: AgentId, model: string | null, external?: MenuProviderModel) => void
  onValues: (optionId: string, value: string | boolean) => void
  timeLimit: TimeLimitMinutes
  onTimeLimit: (timeLimit: TimeLimitMinutes) => void
  kept: KeptRunSessions
  onKept: (kept: KeptRunSessions) => void
  scope: PermissionScope
  onScope: (scope: PermissionScope) => void
  readRoots: readonly string[]
  onReadRoots: (roots: string[]) => void
  onReadRootsError: (message: string | null) => void
  permissionMode: WorkflowPermissionMode | null
  onPermissionMode: (mode: WorkflowPermissionMode | null) => void
  allowSubsessions: boolean
  onAllowSubsessions: (allow: boolean) => void
  target: ReturnType<typeof useBotTarget>
  botId: string | null
  onBotId: (botId: string | null) => void
  reportMode: ReportMode
  onReportMode: (mode: ReportMode) => void
  schedule: Schedule
  savedSchedule: Schedule | null
  /** A one-time routine that has run. */
  done?: boolean
  /** Host fallback IANA time zone for existing legacy schedules that store none. */
  timeZone?: string
  onSchedule: (schedule: Schedule) => void
  onScheduleProblem?: (problem: ScheduleProblem | null) => void
}) {
  const { t } = useTranslation('routines')
  const { t: tBots } = useTranslation('bots')
  const projects = useProjectsStore((s) => s.projects)
  const botsById = useBotsStore((s) => s.byId)
  const homes = useBotsStore((s) => s.homes)
  const homeBots = sortedBots(botsById).filter((bot) => resolveBotHome(bot.id, homes) === hostId)
  const project: Project | null =
    projectPath === null
      ? null
      : (projects.find((shown) => shown.path === projectPath) ?? {
          path: projectPath,
          name: basename(projectPath),
          missing: false,
          lastOpenedAt: 0,
        })
  const limitOptions = TIME_LIMITS.map((minutes) => ({
    value: String(minutes) as `${TimeLimitMinutes}`,
    label: minutesLabel(minutes),
  }))
  const keptOptions = KEPT_RUN_SESSIONS.map((count) => ({
    value: String(count) as `${KeptRunSessions}`,
    label: t('routine.keptRunsOption', { count }),
  }))

  return (
    <div className="k-routine__form">
      <Head title={t('routine.task')} />
      <div className="ui-sg-card k-routine__task">
        <PromptField
          isNew={isNew}
          value={prompt}
          {...(savedPrompt !== undefined ? { savedValue: savedPrompt } : {})}
          initialEditing={initialEditingPrompt}
          {...(promptField !== undefined ? { textareaRef: promptField } : {})}
          onChange={onPrompt}
          {...(onPromptBlur !== undefined ? { onCommit: onPromptBlur } : {})}
          {...(onPromptRevert !== undefined ? { onRevert: onPromptRevert } : {})}
        />
        {(homeBots.length > 0 || botId) && (
          <Row
            title={tBots('channels.routineAssignTitle')}
            note={tBots('channels.routineAssignHint')}
          >
            <Select
              label={tBots('channels.routineAssignTitle')}
              value={botId ?? ''}
              options={[
                { value: '', label: tBots('channels.routineAssignNone') },
                ...(botId && !target.bot
                  ? [{ value: botId, label: t('page.botUnavailable') }]
                  : []),
                ...homeBots.map((bot) => ({
                  value: bot.id,
                  label: `${bot.name} (@${bot.handle})`,
                })),
              ]}
              onChange={(value) => {
                if (!value || resolveBotHome(value) === hostId) onBotId(value || null)
              }}
            />
          </Row>
        )}
        {botId ? (
          <BotTarget
            bot={target.bot}
            hostId={hostId}
            projectPath={projectPath}
            chosen={projectPath !== null || noProject}
            unavailable={target.unavailable}
            onProject={onProject}
          />
        ) : (
          <Row title={t('routine.project')} note={t('routine.projectDescription')}>
            <span className="k-frame">
              <ProjectMenu
                project={project}
                noProject={noProject}
                onError={onProjectError}
                onChoose={onProject}
                {...(projectHost !== undefined ? { host: projectHost } : {})}
              />
            </span>
          </Row>
        )}
        <Row title={t('routine.agent')} note={t('routine.agentDescription')}>
          <span className="k-frame">
            <AgentMenu
              agentId={agentId}
              values={values}
              activeProvider={providerViewOf(values.model)}
              onChoose={onChoose}
              onValues={onValues}
              hostId={hostId}
            />
          </span>
        </Row>
        {botId && (
          <Row title={t('routine.reportTitle')} note={t('routine.reportHelp')}>
            <Select
              label={t('routine.reportTitle')}
              value={reportMode}
              options={[
                { value: 'always', label: t('routine.reportAlways') },
                { value: 'errors', label: t('routine.reportErrors') },
                { value: 'never', label: t('routine.reportNever') },
              ]}
              onChange={(value) => {
                if (isReportMode(value)) onReportMode(value)
              }}
            />
          </Row>
        )}
      </div>
      <Head title={t('routine.schedule')} note={t('routine.scheduleHint')} />
      <ScheduleField
        schedule={schedule}
        saved={savedSchedule}
        done={done}
        {...(timeZone ? { timeZone } : {})}
        onSchedule={onSchedule}
        {...(onScheduleProblem ? { onProblem: onScheduleProblem } : {})}
      />
      <Head title={t('routine.permissions')} note={t('routine.permissionsHint')} />
      <PermissionField
        scope={scope}
        agentId={agentId}
        onChange={onScope}
        readRoots={readRoots}
        onReadRoots={onReadRoots}
        onReadRootsError={onReadRootsError}
        hostId={hostId}
        permissionMode={permissionMode}
        onPermissionMode={onPermissionMode}
        allowSubsessions={allowSubsessions}
        onAllowSubsessions={onAllowSubsessions}
        botBound={botId !== null}
      />
      <Head title={t('routine.limits')} />
      <div className="ui-sg-card">
        <Row title={t('routine.timeLimit')} note={t('routine.timeLimitDescription')}>
          <Select
            label={t('routine.timeLimit')}
            value={String(timeLimit) as `${TimeLimitMinutes}`}
            options={limitOptions}
            onChange={(value) => onTimeLimit(Number(value) as TimeLimitMinutes)}
          />
        </Row>
        <Row title={t('routine.keptRuns')} note={t('routine.keptRunsDescription')}>
          <Select
            label={t('routine.keptRuns')}
            value={String(kept) as `${KeptRunSessions}`}
            options={keptOptions}
            onChange={(value) => onKept(Number(value) as KeptRunSessions)}
          />
        </Row>
      </div>
    </div>
  )
}

/** The page's Back: to the Routines list. */
function leaveRoutine(): void {
  backTo({ kind: 'routines' }, () => openRoutines({ toList: true, restoreScroll: true }))
}

/** Esc leaves the page for the Routines list, as the back link does. */
function useBackOnEscape(): void {
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.key !== 'Escape' || event.defaultPrevented) return
      if (isEditable(event.target)) return
      if (document.querySelector('[data-open][data-slot$="-content"]')) return
      if (useViewStore.getState().settings.open) return
      event.preventDefault()
      leaveRoutine()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [])
}

function checkHostAgentAvailability(
  agentsState: Pick<AgentsStore, 'loaded' | 'order' | 'byId' | 'hosts' | 'hostsLoaded'>,
  agentId: AgentId,
  hostId: string | null,
): AgentAvailability {
  const candidate = agentsOn(agentsState, hostId).byId[agentId]
  if (candidate) return canStart(candidate) && !candidate.hidden
  const loaded = hostId === null ? agentsState.loaded : agentsState.hostsLoaded[hostId] === true
  return loaded ? false : 'unknown'
}

// Mirror the two places a routine may run. The host still resolves canonical paths
// and checks the current grants and folder safety before every run.
function useBotTarget(botId: string | null, hostId: string | null, path: string | null) {
  const bot = useBotsStore((s) =>
    botId && resolveBotHome(botId, s.homes) === hostId ? (s.byId[botId] ?? null) : null,
  )
  const other = useOtherHost(hostId)
  if (!bot || !path) return { bot, unavailable: !!botId && !bot }
  const platform = other?.platform ?? hostPlatform()
  const granted = (source: 'project' | 'extra_folder') =>
    grantLevelForTarget(bot.grants, [], { hostId: null, path: hostPath(path), source }, platform)
  const unavailable =
    hostOfPath(path) !== hostId || (!granted('project') && !granted('extra_folder'))
  return { bot, unavailable }
}

function resolveBotHome(botId: string, homes = useBotsStore.getState().homes): string | null {
  return Object.hasOwn(homes, botId) ? (homes[botId] ?? null) : botHost(botId)
}

function isKnownRemoteHost(hostId: string): boolean {
  const state = useHostsStore.getState()
  if (state.status === null) return true
  return otherHosts(state).some((h) => h.id === hostId)
}

function initialValues(agentId: AgentId | null, hostId: string | null): OptionValues {
  if (!agentId) return {}
  const store = useAgentOptionsStore.getState()
  const entry = optionsOn(store, hostId)[agentId]
  return entry ? startValues(entry, picksOf(store, hostId, agentId)) : {}
}

/** Values for an agent whose options are not known yet; the run uses only known ids. */
function optionsFrom(values: OptionValues): RoutineOption[] {
  return Object.entries(values).map(([id, value]) => ({ id, value }))
}
