// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/stores/tasks.ts
// The tasks that run through workflows, as each host reports them: their sidebar summaries, and the
// full view of each task a page or card has read. The host sends the full view on every change.

import { TASK_START_SCOPE } from '@shared/pending-send'
import { sendOnce } from '@renderer/lib/send-once'
import { create } from 'zustand'
import { PendingSnapshots } from '@renderer/lib/pending-snapshots'
import type { HostParams, SessionSummary } from '@shared/agent-host'
import type { TaskSummary, TaskView } from '@shared/workflow'
import { buildWorkflowStepRows, type WorkflowStepRow } from '@shared/workflow-step-rows'
import { errorMessage, hostAt, learnTaskHost, taskHost } from '@renderer/lib/host'
import { i18n } from '@renderer/lib/i18n'
import { useSessionsStore } from './sessions'
import { WORKFLOW_ATTACHMENTS_FEATURE } from '@shared/remote/protocol'
import { useWebHostStore } from './web-host'

interface TasksStore {
  summaries: Record<string, TaskSummary>
  views: Record<string, TaskView>
  /** The host each task runs on, null being this computer. */
  hosts: Record<string, string | null>
  /** This computer's list was read. */
  loaded: boolean
  error: string | null
  /** Reads the tasks of the host named, null being this computer. */
  load(hostId?: string | null): Promise<void>
  /** Reads one task in full, for its page. */
  read(taskId: string): Promise<TaskView>
  receive(view: TaskView, hostId: string | null): void
  removed(taskId: string, hostId?: string | null): void
  /** Starts a task on the host of its project. */
  start(params: HostParams<'tasks.start'>, hostId: string | null): Promise<TaskView>
}

/** 轻量比对侧栏依赖的 TaskSummary 字段，摘要未变化时不换引用，避免侧栏整树无意义重绘。 */
function sameTaskSummary(a: TaskSummary | undefined, b: TaskSummary): boolean {
  if (!a) return false
  if (
    a.title !== b.title ||
    a.status !== b.status ||
    a.end !== b.end ||
    a.at !== b.at ||
    a.needsYou !== b.needsYou ||
    a.error !== b.error ||
    a.running !== b.running ||
    a.pinnedAt !== b.pinnedAt ||
    a.archivedAt !== b.archivedAt ||
    a.unread !== b.unread ||
    a.updatedAt !== b.updatedAt ||
    a.sendBackLimit !== b.sendBackLimit ||
    a.steps.length !== b.steps.length ||
    (a.edges?.length ?? -1) !== (b.edges?.length ?? -1) ||
    a.agents.length !== b.agents.length
  ) {
    return false
  }
  for (let i = 0; i < a.steps.length; i++) {
    const s1 = a.steps[i]!
    const s2 = b.steps[i]!
    if (
      s1.id !== s2.id ||
      s1.displayName !== s2.displayName ||
      s1.state !== s2.state ||
      s1.rounds !== s2.rounds ||
      s1.agentId !== s2.agentId ||
      s1.sessionId !== s2.sessionId ||
      s1.startedAt !== s2.startedAt ||
      s1.roundStartedAt !== s2.roundStartedAt ||
      s1.endedAt !== s2.endedAt ||
      s1.mode !== s2.mode
    ) {
      return false
    }
    const r1 = s1.roundSessions
    const r2 = s2.roundSessions
    if ((r1?.length ?? 0) !== (r2?.length ?? 0)) return false
    if (r1 && r2) {
      for (let j = 0; j < r1.length; j++) {
        const aRef = r1[j]!
        const bRef = r2[j]!
        if (
          aRef.roundId !== bRef.roundId ||
          aRef.n !== bRef.n ||
          aRef.sessionId !== bRef.sessionId ||
          aRef.agentId !== bRef.agentId ||
          aRef.hostId !== bRef.hostId
        ) {
          return false
        }
      }
    }
  }
  if (a.edges && b.edges) {
    for (let i = 0; i < a.edges.length; i++) {
      const e1 = a.edges[i]!
      const e2 = b.edges[i]!
      if (
        e1.from !== e2.from ||
        e1.outcome !== e2.outcome ||
        e1.label !== e2.label ||
        e1.end !== e2.end ||
        e1.back !== e2.back ||
        e1.taken !== e2.taken ||
        e1.limit !== e2.limit ||
        e1.to.length !== e2.to.length
      ) {
        return false
      }
      for (let j = 0; j < e1.to.length; j++) {
        if (e1.to[j] !== e2.to[j]) return false
      }
    }
  }
  for (let i = 0; i < a.agents.length; i++) {
    if (a.agents[i] !== b.agents[i]) return false
  }
  return true
}

const lists = new PendingSnapshots<string | null>()
const reads = new Map<string, { hostId: string | null }>()

export const useTasksStore = create<TasksStore>()((set, get) => ({
  summaries: {},
  views: {},
  hosts: {},
  loaded: false,
  error: null,
  async load(hostId = null) {
    const changed = lists.begin(hostId)
    try {
      const list = await hostAt(hostId, 'tasks.list', undefined)
      if (!lists.finish(hostId, changed)) return
      set((state) => {
        const summaries = { ...state.summaries }
        const hosts = { ...state.hosts }
        const present = new Set(list.map((task) => task.id))
        let views = state.views
        for (const [id, on] of Object.entries(hosts)) {
          if (on !== hostId || present.has(id) || changed.has(id)) continue
          delete summaries[id]
          delete hosts[id]
          reads.delete(id)
          if (views[id]) {
            if (views === state.views) views = { ...state.views }
            delete views[id]
          }
        }
        for (const summary of list) {
          const id = summary.id
          const before = summaries[id]
          if (
            changed.has(id) ||
            (before && (hosts[id] !== hostId || before.updatedAt > summary.updatedAt))
          )
            continue
          if (!sameTaskSummary(before, summary)) summaries[id] = summary
          hosts[id] = hostId
          learnTaskHost(id, hostId)
        }
        return hostId === null
          ? { summaries, views, hosts, loaded: true, error: null }
          : { summaries, views, hosts }
      })
    } catch (error) {
      if (lists.finish(hostId, changed) && hostId === null)
        set({ loaded: true, error: errorMessage(error) })
    }
  },
  async read(taskId) {
    const read = { hostId: taskHost(taskId) }
    reads.set(taskId, read)
    try {
      const view = await hostAt(read.hostId, 'tasks.get', { taskId })
      if (reads.get(taskId) === read && read.hostId === taskHost(taskId)) {
        get().receive(view, read.hostId)
      }
      return get().views[taskId] ?? view
    } finally {
      if (reads.get(taskId) === read) reads.delete(taskId)
    }
  },
  receive(view, hostId) {
    const current = get().summaries[view.id]
    if (current && (get().hosts[view.id] !== hostId || current.updatedAt > view.updatedAt)) return
    lists.changed(hostId, view.id)
    reads.delete(view.id)
    learnTaskHost(view.id, hostId)
    set((state) => {
      const summaryUnchanged = sameTaskSummary(state.summaries[view.id], view)
      const hostUnchanged = state.hosts[view.id] === hostId
      return {
        summaries: summaryUnchanged ? state.summaries : { ...state.summaries, [view.id]: view },
        views: { ...state.views, [view.id]: view },
        hosts: hostUnchanged ? state.hosts : { ...state.hosts, [view.id]: hostId },
      }
    })
  },
  removed(taskId, hostId = taskHost(taskId)) {
    lists.changed(hostId, taskId)
    if (reads.get(taskId)?.hostId === hostId) reads.delete(taskId)
    if (get().hosts[taskId] !== hostId) return
    set((state) => {
      const summaries = { ...state.summaries }
      const views = { ...state.views }
      const hosts = { ...state.hosts }
      delete summaries[taskId]
      delete views[taskId]
      delete hosts[taskId]
      return { summaries, views, hosts }
    })
  },
  async start(params, hostId) {
    if (params.attachmentIds?.length && (hostId !== null || window.tutti.client === 'web')) {
      const connection =
        hostId === null
          ? useWebHostStore.getState().host?.connection
          : (await import('./hosts')).useHostsStore
              .getState()
              .status?.hosts?.find((h) => h.id === hostId)?.connection
      if (
        connection?.state !== 'online' ||
        !connection.features?.includes(WORKFLOW_ATTACHMENTS_FEATURE)
      ) {
        throw new Error(i18n.t('tasks:editor.updateForAttachments'))
      }
    }
    const language = params.language ?? (i18n.language || undefined)
    const sent = language ? { ...params, language } : params
    const view = await sendOnce({
      place: 'workflow',
      hostId,
      scope: TASK_START_SCOPE,
      sent,
      send: (requestId) => hostAt(hostId, 'tasks.start', { ...sent, requestId }),
    })
    get().receive(view, hostId)
    return view
  },
}))

/** A connection to another host opened: its tasks are read again. */
export function tasksHostOpened(hostId: string): void {
  void useTasksStore.getState().load(hostId)
}

/** The connection to another host ended: its tasks leave the sidebar. */
export function tasksHostClosed(hostId: string): void {
  lists.close(hostId)
  for (const [id, read] of reads) if (read.hostId === hostId) reads.delete(id)
  useTasksStore.setState((state) => {
    const summaries = { ...state.summaries }
    const views = { ...state.views }
    const hosts = { ...state.hosts }
    for (const [id, on] of Object.entries(state.hosts)) {
      if (on !== hostId) continue
      delete summaries[id]
      delete views[id]
      delete hosts[id]
    }
    return { summaries, views, hosts }
  })
}

/** The task a step's session works for, from its summary. */
export function stepTask(taskId: string | undefined | null): TaskSummary | undefined {
  return taskId ? useTasksStore.getState().summaries[taskId] : undefined
}

/** The tasks a project's group lists: neither pinned nor archived, the latest first. */
export function listedTasks(
  summaries: Record<string, TaskSummary>,
  projectPath: string | readonly string[],
): TaskSummary[] {
  const matches =
    typeof projectPath === 'string'
      ? (task: TaskSummary) => task.projectPath === projectPath
      : (task: TaskSummary) => projectPath.includes(task.projectPath)
  return Object.values(summaries)
    .filter((task) => matches(task) && !task.pinnedAt && !task.archivedAt)
    .sort((a, b) => b.updatedAt - a.updatedAt)
}

/** The pinned tasks across the projects, in the order they were pinned. */
export function pinnedTasks(summaries: Record<string, TaskSummary>): TaskSummary[] {
  return Object.values(summaries)
    .filter((task) => !!task.pinnedAt && !task.archivedAt)
    .sort((a, b) => (a.pinnedAt ?? 0) - (b.pinnedAt ?? 0))
}

/** The latest task a suggestion card in the session started, if any. */
export function taskFrom(
  summaries: Record<string, TaskSummary>,
  sessionId: string,
): TaskSummary | undefined {
  let found: TaskSummary | undefined
  for (const task of Object.values(summaries)) {
    if (task.from?.sessionId !== sessionId) continue
    if (!found || task.createdAt > found.createdAt) found = task
  }
  return found
}

/** The tasks that wait for the person or are stuck, the latest first. */
export function needingTasks(summaries: Record<string, TaskSummary>): TaskSummary[] {
  return Object.values(summaries)
    .filter((task) => !task.archivedAt && task.status === 'running' && task.needsYou)
    .sort((a, b) => b.updatedAt - a.updatedAt)
}

/** A started step under its task's row: its session's id, or the step's own for a person's step. */
export type StepRow = WorkflowStepRow

/** The steps that started (including distinct historical round sessions), in order under their task. */
export function startedSteps(task: TaskSummary): StepRow[] {
  return buildWorkflowStepRows(task)
}

/**
 * Whether the main area shows the task's page, one of its steps' sessions or the conversation it
 * started from, `originId`.
 */
export function taskShown(
  main: { kind: string; taskId?: string; sessionId?: string },
  taskId: string,
  byId: Record<string, SessionSummary>,
  originId?: string,
): boolean {
  if (main.kind === 'task') return main.taskId === taskId
  if (main.kind !== 'session' || !main.sessionId) return false
  return main.sessionId === originId || byId[main.sessionId]?.task?.taskId === taskId
}

/** Whether a task's row shows its steps: as the user left it, else while it is in front. */
export function taskExpanded(
  view: {
    main: { kind: string; taskId?: string; sessionId?: string }
    expandedParents: Record<string, boolean>
  },
  taskId: string,
  byId: Record<string, SessionSummary>,
  originId?: string,
): boolean {
  return view.expandedParents[taskId] ?? taskShown(view.main, taskId, byId, originId)
}

/**
 * Reads the summaries of a task's step sessions into the session list, which leaves them out, so
 * their rows show their state and open them.
 */
export async function loadTaskSessions(taskId: string): Promise<void> {
  const summaries = await hostAt(taskHost(taskId), 'tasks.sessions', { taskId })
  const store = useSessionsStore.getState()
  for (const summary of summaries) store.upsert(summary)
}
