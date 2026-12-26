import { type NewRoutineHostScope } from '@shared/routine-new-draft'
import { hostOfPath } from '@renderer/lib/host-paths'
// Routines and their runs, as each host reports them: this computer's, and those of the other
// hosts it connects to, kept after a host's connection ends so its page shows what was last read.
// The pages read this store.

import { create } from 'zustand'
import { PendingSnapshots } from '@renderer/lib/pending-snapshots'
import type { RoutineList } from '@shared/agent-host'
import type { WorkflowPermissionMode } from '@shared/permission-modes'
import {
  isActiveRun,
  type KeptRunSessions,
  type PermissionScope,
  type RoutineChanges,
  type RoutineDraft,
  type RoutineRun,
  type RoutineView,
  type RunView,
  type RoutinesProblem,
  type Schedule,
  type TimeLimitMinutes,
} from '@shared/routines'
import type { AgentId } from '@shared/thread'
import { withScheduleTimeZone } from '@shared/schedule'
import { errorMessage, host, hostAt, learnRoutineHost, routineHost } from '@renderer/lib/host'
import type { OptionValues } from './agent-options'
import { otherHosts, useHostsStore } from './hosts'

export interface RunsState {
  items: RunView[]
  /** The cursor of the page before these, or null at the run's first. */
  older: number | null
  loading: boolean
  error: string | null
}

/** The run that ended last, for the pages' live region. */
export interface RunEnding {
  run: RoutineRun
  name: string
}

/** What became of the last read of a host's routines. */
export interface RoutinesRead {
  /** A read finished, or failed. */
  loaded: boolean
  /** A read succeeded once, so the list holds what the host last said. */
  read: boolean
  problem: RoutinesProblem | null
  error: string | null
}

interface OtherRoutines extends RoutinesRead {
  /** The host's routines in the list, in its own order. */
  ids: string[]
  /** The remote host's reported IANA time zone, if known. */
  timeZone: string | null
}

/** 新建例程页未提交的表单草稿（切去其他会话再返回例程时恢复，非持久化）。 */
export interface NewRoutineFormDraft {
  hostScope: NewRoutineHostScope
  hostId: string | null
  key: string
  name: string
  prompt: string
  projectPath: string | null
  projectChosen: boolean
  agentId: AgentId | null
  userPickedAgent: boolean
  values: OptionValues
  timeLimit: TimeLimitMinutes
  kept: KeptRunSessions
  scope: PermissionScope
  readRoots: string[]
  permissionMode: WorkflowPermissionMode | null
  allowSubsessions: boolean
  reportMode: NonNullable<RoutineView['reportMode']>
  botId: string | null
  schedule: Schedule
}

/** 已有例程详情页尚未失焦提交的临时编辑内容（按 routineId 索引，非持久化）。 */
export interface RoutineEditingDraft {
  name: string
  prompt: string
}

interface RoutinesStore {
  /** Every host's routines, this computer's first. */
  byId: Record<string, RoutineView>
  order: string[]
  /** This computer's read, as the rest of the window waits for it. */
  loaded: boolean
  /** Set when `routines.json` could not be read; the list is empty and a notice says so. */
  problem: RoutinesProblem | null
  error: string | null
  /** This host's reported IANA time zone, if known. */
  timeZone: string | null
  /** Each other host's read, by its id. */
  others: Record<string, OtherRoutines>
  runs: Record<string, RunsState>
  ending: RunEnding | null
  /** 新建例程页未提交的表单草稿。 */
  newDrafts: Record<string, NewRoutineFormDraft>
  /** 已有例程详情页未失焦保存的临时编辑草稿。 */
  editingDrafts: Record<string, RoutineEditingDraft>
  /** Reads the routines of the host named, null being this computer. */
  load(hostId?: string | null): Promise<void>
  receive(routine: RoutineView, hostId?: string | null): void
  removed(routineId: string, hostId?: string | null): void
  receiveRun(run: RoutineRun, hostId?: string | null): void
  loadRuns(routineId: string, more?: boolean): Promise<void>
  runNow(routineId: string): Promise<RoutineRun>
  /** Cancels an active run on the host that owns the routine. */
  cancelRun(routineId: string, runId: string): Promise<void>
  /** Creates the routine on the host named, null being this computer. */
  create(draft: RoutineDraft, hostId?: string | null): Promise<RoutineView>
  update(routineId: string, changes: RoutineChanges): Promise<RoutineView>
  remove(routineId: string): Promise<void>
  markSeen(routineId: string): Promise<void>
  markAllSeen(routineIds: readonly string[]): Promise<void>
}

const UNREAD: OtherRoutines = {
  loaded: false,
  read: false,
  problem: null,
  error: null,
  ids: [],
  timeZone: null,
}

type State = Pick<RoutinesStore, 'byId' | 'order' | 'others' | 'runs'>

/** The ids of the host's routines in the list, null being this computer. */
function idsOn(state: State, hostId: string | null): string[] {
  if (hostId !== null) return state.others[hostId]?.ids ?? []
  return state.order.filter((id) => routineHost(id) === null)
}

/** The list with the host's routines replaced by `routines`, this computer's kept first. */
function withHostList(
  state: State,
  hostId: string | null,
  routines: RoutineView[],
): Pick<State, 'byId' | 'order' | 'runs'> & { ids: string[] } {
  const before = new Set(idsOn(state, hostId))
  const taken = routines.filter((routine) => learnRoutineHost(routine.id, hostId))
  const ids = taken.map((routine) => routine.id)
  const kept = new Set(ids)
  const byId = { ...state.byId }
  const runs = { ...state.runs }
  for (const id of before) {
    if (kept.has(id)) continue
    histories.close(id)
    interrupted.delete(id)
    delete byId[id]
    delete runs[id]
  }
  for (const routine of taken) byId[routine.id] = routine
  const rest = state.order.filter((id) => !before.has(id) && !kept.has(id))
  return { byId, order: hostId === null ? [...ids, ...rest] : [...rest, ...ids], runs, ids }
}

const lists = new PendingSnapshots<string | null>()
const histories = new PendingSnapshots<string>()
const interrupted = new Set<string>()

function needsHistory(state: State, id: string): boolean {
  const page = state.runs[id]
  const routine = state.byId[id]
  if (!page || !routine || page.loading) return false
  if (interrupted.has(id) || page.error) return true
  return [routine.activeRun, routine.lastRun].some(
    (run) =>
      run &&
      !page.items.some(
        (item) =>
          item.id === run.id && item.status === run.status && item.sessionId === run.sessionId,
      ),
  )
}

export const useRoutinesStore = create<RoutinesStore>()((set, get) => ({
  byId: {},
  order: [],
  loaded: false,
  problem: null,
  error: null,
  timeZone: null,
  others: {},
  runs: {},
  ending: null,
  newDrafts: {},
  editingDrafts: {},

  async load(hostId = null) {
    const changed = lists.begin(hostId)
    try {
      const list: RoutineList = await hostAt(hostId, 'routines.list', undefined)
      if (!lists.finish(hostId, changed)) return
      set((state) => {
        const next: RoutineView[] = []
        for (const routine of list.routines) {
          if (changed.has(routine.id)) continue
          const previous = state.byId[routine.id]
          next.push(
            previous && routineHost(routine.id) === hostId && previous.updatedAt > routine.updatedAt
              ? previous
              : routine,
          )
        }
        for (const id of changed) {
          const latest = state.byId[id]
          if (latest && routineHost(id) === hostId) next.push(latest)
        }
        const { ids, ...lists } = withHostList(state, hostId, next)
        if (hostId === null) {
          return {
            ...lists,
            loaded: true,
            problem: list.problem,
            error: null,
            timeZone: list.timeZone ?? null,
          }
        }
        const read: OtherRoutines = {
          loaded: true,
          read: true,
          problem: list.problem,
          error: null,
          ids,
          timeZone: list.timeZone ?? null,
        }
        return { ...lists, others: { ...state.others, [hostId]: read } }
      })
      const state = get()
      for (const id of idsOn(state, hostId)) {
        if (needsHistory(state, id)) void state.loadRuns(id)
      }
    } catch (error) {
      if (!lists.finish(hostId, changed)) return
      const message = errorMessage(error)
      if (hostId === null) set({ loaded: true, error: message })
      else {
        set((state) => ({
          others: {
            ...state.others,
            [hostId]: { ...(state.others[hostId] ?? UNREAD), loaded: true, error: message },
          },
        }))
      }
    }
  },

  receive(routine, hostId = null) {
    const previous = get().byId[routine.id]
    if (previous && routineHost(routine.id) === hostId && previous.updatedAt > routine.updatedAt)
      return
    if (!learnRoutineHost(routine.id, hostId)) return
    lists.changed(hostId, routine.id)
    set((state) => {
      const known = state.order.includes(routine.id)
      const others =
        hostId === null || state.others[hostId]?.ids.includes(routine.id)
          ? state.others
          : {
              ...state.others,
              [hostId]: {
                ...(state.others[hostId] ?? UNREAD),
                ids: [...(state.others[hostId]?.ids ?? []), routine.id],
              },
            }
      return {
        byId: { ...state.byId, [routine.id]: routine },
        order: known ? state.order : [...state.order, routine.id],
        others,
      }
    })
  },

  removed(routineId, hostId = null) {
    lists.changed(hostId, routineId)
    // A host removes only its own.
    if (routineHost(routineId) !== hostId) return
    histories.close(routineId)
    interrupted.delete(routineId)
    set((state) => {
      const byId = { ...state.byId }
      delete byId[routineId]
      const runs = { ...state.runs }
      delete runs[routineId]
      const own = hostId === null ? undefined : state.others[hostId]
      return {
        byId,
        order: state.order.filter((id) => id !== routineId),
        runs,
        others:
          hostId === null || !own
            ? state.others
            : {
                ...state.others,
                [hostId]: { ...own, ids: own.ids.filter((id) => id !== routineId) },
              },
      }
    })
  },

  receiveRun(run, hostId = null) {
    if (routineHost(run.routineId) !== hostId) return
    set((state) => {
      const routine = state.byId[run.routineId]
      if (!routine) return state
      lists.changed(hostId, run.routineId)
      histories.changed(run.routineId, run.id)
      const wasActive = routine.activeRun?.id === run.id
      const active = isActiveRun(run.status)
        ? run
        : routine.activeRun?.id === run.id
          ? null
          : routine.activeRun
      const ended = !isActiveRun(run.status)
      const lastRun = ended
        ? routine.lastRun?.id === run.id ||
          !routine.lastRun ||
          (run.endedAt ?? 0) >= (routine.lastRun.endedAt ?? 0)
          ? run
          : routine.lastRun
        : routine.lastRun
      const next: RoutineView = { ...routine, activeRun: active, lastRun }
      const cache = state.runs[run.routineId]
      const runs = cache ? { ...state.runs, [run.routineId]: withRun(cache, run) } : state.runs
      return {
        byId: { ...state.byId, [routine.id]: next },
        runs,
        ending: ended && wasActive ? { run, name: routine.name } : state.ending,
      }
    })
  },

  async loadRuns(routineId, more = false) {
    const current = get().runs[routineId]
    if (current?.loading || (more && !current?.older)) return
    const changed = histories.begin(routineId)
    interrupted.delete(routineId)
    if (!more) {
      // The runs read before show until the newest arrive.
      set((state) => ({
        runs: {
          ...state.runs,
          [routineId]: {
            items: current?.items ?? [],
            older: current?.older ?? null,
            loading: true,
            error: null,
          },
        },
      }))
    } else {
      if (!current?.older) return
      set((state) => ({
        runs: { ...state.runs, [routineId]: { ...current, loading: true, error: null } },
      }))
    }
    const before = more ? (current?.older ?? undefined) : undefined
    try {
      const page = await host('routines.runs', { routineId, ...(before ? { before } : {}) })
      if (!histories.finish(routineId, changed)) return
      set((state) => {
        const shown = state.runs[routineId]
        if (!shown) return state
        const kept = more ? shown.items : shown.items.filter((item) => changed.has(item.id))
        const pending = new Map(kept.map((item) => [item.id, item]))
        const fresh: RunView[] = []
        for (const run of page.runs) {
          const updated = pending.get(run.id)
          if (updated && more) continue
          pending.delete(run.id)
          fresh.push(
            updated
              ? {
                  ...updated,
                  session: updated.sessionId === run.sessionId ? run.session : updated.session,
                }
              : run,
          )
        }
        const items = [...pending.values(), ...fresh]
        return {
          runs: {
            ...state.runs,
            [routineId]: { items, older: page.older, loading: false, error: null },
          },
        }
      })
    } catch (error) {
      if (!histories.finish(routineId, changed)) return
      set((state) => {
        const shown = state.runs[routineId]
        if (!shown) return state
        return {
          runs: {
            ...state.runs,
            [routineId]: { ...shown, loading: false, error: errorMessage(error) },
          },
        }
      })
    }
  },

  async runNow(routineId) {
    const run = await host('routines.runNow', { routineId })
    get().receiveRun(run, routineHost(routineId))
    return run
  },

  async cancelRun(routineId, runId) {
    await hostAt(routineHost(routineId), 'routines.cancelRun', { runId })
  },

  async create(draft, hostId = null) {
    const normalized: RoutineDraft = {
      ...draft,
      trigger: {
        kind: 'schedule',
        schedule: withScheduleTimeZone(draft.trigger.schedule),
      },
    }
    const routine = await hostAt(hostId, 'routines.create', normalized)
    get().receive(routine, hostId)
    return routine
  },

  async update(routineId, changes) {
    // The switch moves at once, and goes back if the host refuses.
    const { enabled } = changes
    const flip = (on: boolean) =>
      set((state) => {
        const shown = state.byId[routineId]
        if (!shown || shown.enabled === on) return state
        return { byId: { ...state.byId, [routineId]: { ...shown, enabled: on } } }
      })
    const was = get().byId[routineId]?.enabled
    if (enabled !== undefined) flip(enabled)
    const normalizedChanges: RoutineChanges = changes.trigger
      ? {
          ...changes,
          trigger: {
            kind: 'schedule',
            schedule: withScheduleTimeZone(
              changes.trigger.schedule,
              hostTimeZoneOf(get(), routineHost(routineId)),
            ),
          },
        }
      : changes
    try {
      const routine = await host('routines.update', { routineId, changes: normalizedChanges })
      get().receive(routine, routineHost(routineId))
      return routine
    } catch (error) {
      if (enabled !== undefined && was !== undefined) flip(was)
      throw error
    }
  },

  async remove(routineId) {
    await host('routines.delete', { routineId })
    get().removed(routineId, routineHost(routineId))
  },

  async markSeen(routineId) {
    const routine = get().byId[routineId]
    if (!routine) return
    await host('routines.markSeen', { routineId })
    if (get().byId[routineId] !== routine) return
    lists.changed(routineHost(routineId), routineId)
    set((state) => {
      const shown = state.byId[routineId]
      if (!shown) return state
      return {
        byId: { ...state.byId, [routineId]: { ...shown, unseen: { failed: 0, ended: 0 } } },
      }
    })
  },

  async markAllSeen(routineIds) {
    const unique = Array.from(new Set(routineIds)).filter((id) => {
      const routine = get().byId[id]
      return routine !== undefined && (routine.unseen.ended > 0 || routine.unseen.failed > 0)
    })
    if (unique.length === 0) return
    const results = await Promise.allSettled(unique.map((id) => get().markSeen(id)))
    const failed = results.find(
      (result): result is PromiseRejectedResult => result.status === 'rejected',
    )
    if (failed) throw failed.reason
  },
}))

/** Puts a run into a routine's loaded page, replacing it where it is and adding it at the top. */
function withRun(cache: RunsState, run: RoutineRun): RunsState {
  const at = cache.items.findIndex((item) => item.id === run.id)
  if (at >= 0) {
    const items = [...cache.items]
    items[at] = { ...run, session: items[at]!.session }
    return { ...cache, items }
  }
  const newest = cache.items[0]
  const order = run.endedAt ?? run.startedAt ?? run.scheduledFor ?? 0
  const newestOrder = newest ? (newest.endedAt ?? newest.startedAt ?? newest.scheduledFor ?? 0) : -1
  if (newest && order < newestOrder) return cache
  return { ...cache, items: [{ ...run, session: null }, ...cache.items] }
}

/** A routine's page, loaded with its runs. */
export function loadRoutinePage(routineId: string): void {
  const store = useRoutinesStore.getState()
  if (!store.loaded) void store.load()
  void store.loadRuns(routineId)
}

const NOT_READ: RoutinesRead = { loaded: false, read: false, problem: null, error: null }

/** The last reported IANA time zone of `hostId`, or undefined if unknown. */
export function hostTimeZoneOf(
  state: Pick<RoutinesStore, 'timeZone' | 'others'>,
  hostId: string | null,
): string | undefined {
  const zone = hostId === null ? state.timeZone : state.others[hostId]?.timeZone
  return zone ?? undefined
}

/** The last read of the host's routines, null being this computer. */
export function routinesRead(
  state: Pick<RoutinesStore, 'loaded' | 'problem' | 'error' | 'others'>,
  hostId: string | null,
): RoutinesRead {
  if (hostId !== null) return state.others[hostId] ?? NOT_READ
  return { loaded: state.loaded, read: state.loaded, problem: state.problem, error: state.error }
}

/** A connection to another host opened: its routines are read again. */
export function routinesHostOpened(hostId: string): void {
  void useRoutinesStore.getState().load(hostId)
}

/**
 * The connection to another host ended: its routines stay as last read while this computer still
 * knows the host, and leave the list once it does not.
 */
export function routinesHostClosed(hostId: string): void {
  lists.close(hostId)
  const known = otherHosts(useHostsStore.getState()).some((h) => h.id === hostId)
  useRoutinesStore.setState((state) => {
    const own = state.others[hostId]
    let runs = state.runs
    for (const id of own?.ids ?? []) {
      histories.close(id)
      if (!known) interrupted.delete(id)
      const page = runs[id]
      if (known && page?.loading) {
        interrupted.add(id)
        if (runs === state.runs) runs = { ...state.runs }
        runs[id] = { ...page, loading: false }
      }
    }
    if (known) return runs === state.runs ? state : { runs }
    const newDrafts = Object.fromEntries(
      Object.entries(state.newDrafts).filter(
        ([, draft]) =>
          draft.hostScope !== 'host:' + hostId &&
          draft.hostId !== hostId &&
          (!draft.projectPath || hostOfPath(draft.projectPath) !== hostId),
      ),
    )
    if (!own) return { newDrafts }
    const gone = new Set(own.ids)
    const byId = { ...state.byId }
    runs = { ...state.runs }
    for (const id of gone) {
      delete byId[id]
      delete runs[id]
    }
    const others = { ...state.others }
    delete others[hostId]
    return {
      byId,
      runs,
      others,
      newDrafts,
      order: state.order.filter((id) => !gone.has(id)),
    }
  })
}

/** 保存新建例程页未提交的表单草稿。 */
export function setNewRoutineDraft(newDraft: NewRoutineFormDraft): void {
  useRoutinesStore.setState(({ newDrafts }) => ({
    newDrafts: { ...newDrafts, [newDraft.key]: newDraft },
  }))
}

/** 清空新建例程页草稿（创建成功、点击取消或开启全新新建流程时调用）。 */
export function clearNewRoutineDraft(key?: string): void {
  useRoutinesStore.setState(({ newDrafts }) => {
    const drafts = { ...newDrafts }
    if (key !== undefined) delete drafts[key]
    else for (const id of Object.keys(drafts)) if (id.endsWith(':::')) delete drafts[id]
    return { newDrafts: drafts }
  })
}

/** 暂存已有例程详情页未失焦保存的名称/提示词改动。 */
export function setRoutineEditingDraft(routineId: string, draft: RoutineEditingDraft): void {
  useRoutinesStore.setState((s) => ({
    editingDrafts: { ...s.editingDrafts, [routineId]: draft },
  }))
}

/** 清除已有例程详情页的临时编辑草稿。 */
export function clearRoutineEditingDraft(routineId: string): void {
  useRoutinesStore.setState((s) => {
    if (!(routineId in s.editingDrafts)) return s
    const editingDrafts = { ...s.editingDrafts }
    delete editingDrafts[routineId]
    return { editingDrafts }
  })
}
