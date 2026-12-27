import type { TaskLogResult } from '@shared/agent-host'
import type { BackgroundTaskView } from '@shared/thread'
import { AgentRequestError } from '../connection'
import { t } from '../i18n'
import type { ServerEvent } from './protocol'
import { locationQuery, ServerError, type ServerApi } from './server'

interface ShellSession {
  id: string
  cwd: string
  running?: boolean
}

interface Shell {
  owner: ShellSession
  root: string
  visible: boolean
  task: BackgroundTaskView
}

interface Reading {
  touched: Set<string>
  owners: Set<ShellSession>
}

function object(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

function validId(value: unknown): value is string {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value)
}

function unavailable(): AgentRequestError {
  return new AgentRequestError('agent_error', t('session.noBackgroundTask'))
}

/** OpenCode reports every shell, including foreground commands, on the same event stream.
 * A tool can move a foreground command to the background when its wait runs out. */
export class OpenCodeShells {
  private readonly byId = new Map<string, Shell>()
  private readonly reads = new Map<string, Reading>()

  constructor(
    private readonly host: {
      api: () => ServerApi
      session: (id: string) => ShellSession | undefined
      root: (id: string) => string
      publish: (root: string, tasks: BackgroundTaskView[], ended: boolean) => void
    },
  ) {}

  private tasks(root: string): Shell[] {
    return [...this.byId.values()].filter((shell) => shell.root === root && shell.visible)
  }

  running(root: string): boolean {
    return this.tasks(root).some((s) => s.task.status === 'running')
  }

  private publish(root: string, ended = false): void {
    const tasks = this.tasks(root).sort((a, b) => b.task.startedAt - a.task.startedAt)
    let retained = 0
    const rows: BackgroundTaskView[] = []
    for (const shell of tasks) {
      if (shell.task.status !== 'running' && ++retained > 32) this.byId.delete(shell.task.id)
      else rows.push(shell.task)
    }
    this.host.publish(root, rows, ended)
  }

  private parse(info: unknown): Shell | undefined {
    if (
      !object(info) ||
      !validId(info.id) ||
      !object(info.metadata) ||
      !validId(info.metadata.sessionID) ||
      typeof info.command !== 'string' ||
      !object(info.time) ||
      typeof info.time.started !== 'number' ||
      !Number.isFinite(info.time.started) ||
      info.status !== 'running'
    )
      return
    const owner = this.host.session(info.metadata.sessionID)
    if (!owner) return
    const command = info.command.slice(0, 4096)
    return {
      owner,
      root: this.host.root(owner.id),
      visible: info.metadata.background === true,
      task: {
        id: info.id,
        title: command.slice(0, 160),
        command,
        kind: 'shell',
        status: 'running',
        startedAt: info.time.started,
        endedAt: null,
        summary: null,
        stopCapability: 'native',
        outputReadable: true,
      },
    }
  }

  private touch(id: string): void {
    for (const read of this.reads.values()) read.touched.add(id)
  }

  event(event: ServerEvent): void {
    const data = event.data
    if (!object(data)) return
    if (event.type === 'shell.created') {
      const shell = this.parse(data.info)
      if (!shell) return
      this.touch(shell.task.id)
      if (this.byId.has(shell.task.id)) return
      this.byId.set(shell.task.id, shell)
      if (shell.visible) this.publish(shell.root)
      return
    }
    if (event.type === 'session.tool.success') {
      const meta = data.metadata
      if (!object(meta) || meta.status !== 'running' || !validId(meta.shellID)) return
      const shell = this.byId.get(meta.shellID)
      if (!shell || shell.owner.id !== data.sessionID || shell.visible) return
      this.touch(meta.shellID)
      shell.visible = true
      this.publish(shell.root)
      return
    }
    if (!validId(data.id)) return
    if (event.type === 'shell.deleted') this.end(data.id, 'stopped', true)
    else if (event.type === 'shell.exited' && data.status !== 'running') {
      const status =
        data.status === 'killed'
          ? 'stopped'
          : data.status === 'exited' && data.exit === 0
            ? 'completed'
            : 'failed'
      this.end(data.id, status, false)
    }
  }

  private end(id: string, status: BackgroundTaskView['status'], removed: boolean): void {
    this.touch(id)
    const s = this.byId.get(id)
    if (!s) return
    if (!s.visible) {
      this.byId.delete(id)
      return
    }
    const running = s.task.status === 'running'
    if (!running && (!removed || !s.task.outputReadable)) return
    s.task = {
      ...s.task,
      ...(running ? { status, endedAt: Date.now() } : {}),
      ...(removed ? { outputReadable: false } : {}),
      stopCapability: 'none',
    }
    this.publish(s.root, running)
  }

  /** Only reconcile shells for the exact sessions that were attached at the start of this read.
   * A live event for one shell does not invalidate the rest of the folder's result. */
  async refresh(cwd: string, owners: ShellSession[]): Promise<void> {
    const read: Reading = { owners: new Set(owners), touched: new Set() }
    this.reads.set(cwd, read)
    try {
      const res = await this.host
        .api()
        .request<{ data: unknown[] }>('GET', '/api/shell?' + locationQuery(cwd))
      if (this.reads.get(cwd) !== read || !Array.isArray(res?.data)) return
      const keep = new Set<string>()
      const dirty = new Set<string>()
      for (const info of res.data) {
        const shell = this.parse(info)
        if (!shell || !read.owners.has(shell.owner)) continue
        const id = shell.task.id
        keep.add(id)
        if (read.touched.has(id)) continue
        const existing = this.byId.get(id)
        if (existing && (existing.visible || existing.owner !== shell.owner)) continue
        // A foreground command still running after its turn became idle moved to the background.
        // OpenCode keeps the original metadata even if the tool's wait expired during a stream gap.
        const current = existing ?? shell
        if (!existing) this.byId.set(id, current)
        if (!shell.visible && shell.owner.running) continue
        current.visible = true
        dirty.add(current.root)
      }
      for (const [id, s] of this.byId) {
        if (
          !read.owners.has(s.owner) ||
          read.touched.has(id) ||
          keep.has(id) ||
          s.task.status !== 'running'
        )
          continue
        this.byId.delete(id)
        if (s.visible) dirty.add(s.root)
      }
      for (const root of dirty) this.publish(root)
    } catch {
      // A dropped read or an older server cannot prove that a command stopped.
    } finally {
      if (this.reads.get(cwd) === read) this.reads.delete(cwd)
    }
  }

  private owned(root: string, id: string): Shell {
    const s = this.byId.get(id)
    if (!s?.visible || s.root !== root || this.host.session(s.owner.id) !== s.owner)
      throw unavailable()
    return s
  }

  async stop(root: string, id: string): Promise<void> {
    const s = this.owned(root, id)
    if (s.task.status !== 'running') throw unavailable()
    try {
      await this.host
        .api()
        .request(
          'DELETE',
          '/api/shell/' + encodeURIComponent(id) + '?' + locationQuery(s.owner.cwd),
        )
    } catch (error) {
      if (!(error instanceof ServerError && error.tag === 'ShellNotFoundError')) throw error
    }
    if (this.byId.get(id) === s) this.end(id, 'stopped', true)
  }

  async log(
    root: string,
    id: string,
    options?: { beforeOffset?: number; maxBytes?: number },
  ): Promise<TaskLogResult> {
    const shell = this.owned(root, id)
    const read = async (cursor: number, limit: number) => {
      if (this.owned(root, id) !== shell || !shell.task.outputReadable) throw unavailable()
      const path =
        '/api/shell/' +
        encodeURIComponent(id) +
        '/output?' +
        locationQuery(shell.owner.cwd) +
        '&cursor=' +
        cursor +
        '&limit=' +
        limit
      const result = await this.host
        .api()
        .request<{ data: { output: string; cursor: number; size: number; truncated: boolean } }>(
          'GET',
          path,
        )
      const page = result?.data
      if (
        this.owned(root, id) !== shell ||
        !shell.task.outputReadable ||
        typeof page?.output !== 'string' ||
        !Number.isSafeInteger(page.size) ||
        page.size < 0 ||
        !Number.isSafeInteger(page.cursor) ||
        page.cursor < cursor ||
        page.cursor > page.size ||
        page.cursor > cursor + limit
      )
        throw unavailable()
      return page
    }
    const max = Math.min(65536, Math.max(1, options?.maxBytes ?? 8192))
    const first = await read(0, max)
    const end = Math.max(0, Math.min(options?.beforeOffset ?? first.size, first.size))
    if (end === 0) {
      return { output: '', startOffset: 0, endOffset: 0, totalBytes: first.size, hasEarlier: false }
    }
    const start = Math.max(0, end - max)
    const page = start === 0 && first.cursor <= end ? first : await read(start, end - start)
    return {
      output: page.output,
      startOffset: start,
      endOffset: page.cursor,
      totalBytes: page.size,
      hasEarlier: start > 0,
    }
  }

  async close(session: string): Promise<void> {
    const results = await Promise.allSettled(
      [...this.byId.values()]
        .filter(
          (s) =>
            (s.root === session || s.owner.id === session) &&
            s.visible &&
            s.task.status === 'running',
        )
        .map((s) => this.stop(s.root, s.task.id)),
    )
    for (const result of results) if (result.status === 'rejected') throw result.reason
  }

  forget(owner: string): void {
    const roots = new Set<string>()
    for (const [id, shell] of this.byId) {
      if (shell.owner.id !== owner) continue
      this.byId.delete(id)
      if (shell.visible && shell.root !== owner) roots.add(shell.root)
    }
    for (const root of roots) this.publish(root)
  }
}
