import { realpath } from 'node:fs/promises'
import { dirname, isAbsolute, resolve } from 'node:path'
import type { HostEvent, HostMethod, NoProject } from '@shared/agent-host'
import type { PortDevice } from '@shared/remote/device'
import type { RequestContext } from '../rpc'
import type { Binding } from './index'
import type { LayerManager } from './manager'
import type { RootLease } from './roots'
import { digest } from './seed'
import { requireLayer, isRow } from './failure'
import { isInside } from '../paths'

export const supportsLayer = (device: PortDevice | null | undefined) =>
  !device || (device.layerfsV1 === true && !device.workspaceHostId)

// Workspace grants belong to the account. Send receipts and cancellation still belong to one port identity.
export function layerViewer(device: PortDevice | null) {
  return device?.workspaceOwner && supportsLayer(device)
    ? 'workspace:' + device.workspaceOwner
    : (device?.id ?? 'local')
}

export function layerActor(device: PortDevice | null) {
  return device?.workspaceOwner ? layerViewer(device) + '/' + device.id : (device?.id ?? 'local')
}

const permittedRoots = /^(?:files|fs|git|media|paths)\./
const writes =
  /^(?:(?:files|fs)\.(?:write|create|rename|copy|upload|delete|mkdir)|paths\.mkdir|git\.(?:commit|discardChanges|stashPush|stashApply|stashPop|stashDrop|fetch))$/
const disallowed =
  /^git\.(?:switchBranch|pull|push|pushTags|publish|publishBranch|createPullRequest)$/
const needsRoot =
  /^sessions\.(?:prepare|prompt|retry|steer|sendNow|resumeQueue|resumeInterrupted|previewUndoTurn|undoTurn|rewind|putBack|applyMcp|allowProjectConfig|setConfigOption|setProvider|switchAgent|switchBranch|branches|runCommand|runProjectScript|refreshModels|attachEarly|queue|fork|dispatchRemote|delegate|sideAsk|sideSteer|context|contextEstimates|modelRequests|modelRequestsOverview|modelRequestRaw|toolSend)$/
const paths = [
  'projectPath',
  'path',
  'paths',
  'from',
  'to',
  'parent',
  'folder',
  'root',
  'cwd',
  'workingDirectory',
  'sourcePath',
  'destinationPath',
]
const refs =
  /^(?:id|.*[Ss]ession[Ii]d[s]?|parentId|startedBy|preparedId|sourceId|targetId|childId|rootId|from|to|ids)$/

// Only traverse identifiers and reference containers. Never traverse transcript entries or payloads.
function referenced(value: unknown, test: (s: string) => boolean, depth = 0): boolean {
  if (typeof value === 'string') return test(value)
  if (depth > 5 || !value || ArrayBuffer.isView(value)) return false
  if (Array.isArray(value)) return value.some((v) => referenced(v, test, depth + 1))
  if (!isRow(value)) return false
  for (const key of Object.keys(value)) {
    if (
      (refs.test(key) ||
        [
          'source',
          'target',
          'batch',
          'summary',
          'session',
          'sessions',
          'request',
          'origin',
          'owner',
          'action',
          'issue',
          'reference',
          'item',
          'work',
          'entry',
          'references',
          'items',
          'selection',
          'record',
          'remoteStartedBy',
        ].includes(key)) &&
      referenced(value[key], test, depth + 1)
    )
      return true
  }
  return false
}

async function canonicalParent(path: string) {
  let cursor = path
  for (;;) {
    const name = await realpath(cursor).catch((error: NodeJS.ErrnoException) => {
      if (error.code !== 'ENOENT' && error.code !== 'ENOTDIR') throw error
      return null
    })
    if (name !== null) return name
    if (cursor === dirname(cursor)) return cursor
    cursor = dirname(cursor)
  }
}

function legacyPreferences(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(legacyPreferences)
  if (!isRow(value)) return value
  if (value.defaultWorkspace !== 'layerfs' && value.worktreeDefault !== 'layerfs' && !value.layerfs)
    return value
  const copy = { ...value }
  if (copy.defaultWorkspace === 'layerfs') delete copy.defaultWorkspace
  if (copy.worktreeDefault === 'layerfs') delete copy.worktreeDefault
  delete copy.layerfs
  return copy
}

export class LayerGate {
  private readonly synced = new Map<string, Set<string>>()
  constructor(private readonly layers: LayerManager) {}
  advertise(p: NoProject): NoProject {
    return this.layers.visible ? { ...p, layerfs: this.layers.enabled ? 'enabled' : 'existing' } : p
  }
  since({ portId, device }: RequestContext, project: string | undefined, since: number) {
    if (!device || !supportsLayer(device) || !this.layers.index.present) return since
    const seen = this.synced.get(portId) ?? new Set<string>()
    const key = project ?? ''
    if (seen.has(key)) return since
    if (seen.size < 1024) seen.add(key)
    this.synced.set(portId, seen)
    return 0
  }
  close(port: string) {
    this.synced.delete(port)
  }
  private managed = (id: string) => !!this.layers.index.binding(id)
  receives(sessionId: string, device: PortDevice | null, botOwner?: string) {
    const { index } = this.layers
    const owner = index.bindings.get(sessionId)?.owner ?? botOwner
    return supportsLayer(device) && !!owner && owner === digest(index.host, layerViewer(device))
  }
  event(device: PortDevice | undefined, event: HostEvent): HostEvent | null {
    if (supportsLayer(device)) return event
    if (
      event.type === 'layerfs.changed' ||
      (event.type === 'session.summary' && event.summary.layerfs)
    )
      return null
    if (event.type === 'projects.changed')
      return {
        ...event,
        projects: legacyPreferences(event.projects) as typeof event.projects,
        noProject: legacyPreferences(event.noProject) as typeof event.noProject,
      }
    if (!this.layers.index.present) return event
    if (
      'projectPath' in event &&
      typeof event.projectPath === 'string' &&
      this.layers.roots.contains(event.projectPath)
    )
      return null
    return referenced(event, this.managed) ? null : event
  }

  run<T>(
    method: HostMethod,
    value: unknown,
    ctx: RequestContext,
    run: () => T | Promise<T>,
  ): T | Promise<T> {
    const legacy = !supportsLayer(ctx.device)
    const { index, roots } = this.layers
    if (method.startsWith('layerfs.') || method === 'sessions.createLayerfs')
      requireLayer(!legacy, 'unsupported')
    if (legacy && index.present) requireLayer(!referenced(value, this.managed), 'unsupported')

    // Preserve ordinary RPC ordering. An extra await between a snapshot and
    // the port reply can let the next patch overtake the snapshot.
    const dispatch = legacy ? () => this.legacyResult(method, run) : run
    if (!index.present || !isRow(value)) return dispatch()
    const session = typeof value.sessionId === 'string' ? index.binding(value.sessionId) : undefined
    if (!permittedRoots.test(method)) {
      if (!method.startsWith('layerfs.')) {
        for (const field of [
          'path',
          'projectPath',
          'projectOwner',
          'cwd',
          'requestedProjectPath',
        ]) {
          const raw = value[field]
          if (typeof raw === 'string' && isAbsolute(raw))
            requireLayer(!roots.contains(resolve(raw)), 'denied')
        }
      }
      if (!session) return dispatch()
    }
    return this.withRoots(method, value, session, legacy, dispatch)
  }

  private async legacyResult<T>(method: HostMethod, run: () => T | Promise<T>): Promise<T> {
    const result = await run()
    if (method.startsWith('projects.')) return legacyPreferences(result) as T
    if (this.layers.index.present && Array.isArray(result))
      return result.filter((v) => !referenced(v, this.managed)) as T
    return result
  }

  private async withRoots<T>(
    method: HostMethod,
    value: Record<string, unknown>,
    session: Binding | undefined,
    legacy: boolean,
    run: () => T | Promise<T>,
  ): Promise<T> {
    const { index, roots } = this.layers
    const leases: RootLease[] = []
    try {
      if (
        session?.phase === 'ready' &&
        method === 'sessions.open' &&
        session.stage !== 'uncertain'
      ) {
        // Read stored history even when the opening check discovers a missing mount.
        try {
          leases.push(await roots.acquireRoot(session.sessionId, session.generation))
        } catch (error) {
          if (index.binding(session.sessionId)?.phase === 'ready') throw error
        }
      }
      if (session && needsRoot.test(method)) {
        requireLayer(!session.cancel && session.stage !== 'uncertain', 'dispatch')
        requireLayer(
          method !== 'sessions.fork' &&
            method !== 'sessions.dispatchRemote' &&
            method !== 'sessions.delegate',
          'unsupported',
        )
        const undo = method === 'sessions.undoTurn'
        leases.push(await roots.acquireRoot(session.sessionId, session.generation, undo))
        if (undo) this.layers.externalWrite(session)
      }
      if (permittedRoots.test(method)) {
        const write = writes.test(method)
        const base = typeof value.projectPath === 'string' ? value.projectPath : undefined
        let cwd: string | undefined
        const checked = new Set<string>()
        let external = false
        for (const key of paths) {
          const entry = value[key]
          for (const raw of Array.isArray(entry) ? entry : [entry]) {
            if (typeof raw !== 'string') continue
            const name = isAbsolute(raw)
              ? resolve(raw)
              : base && roots.contains(base)
                ? resolve(base, raw)
                : null
            if (!name || checked.has(name)) continue
            checked.add(name)
            if (!roots.contains(name)) {
              if (
                (method.startsWith('fs.') ||
                  method.startsWith('paths.') ||
                  key === 'projectPath') &&
                roots.registered
              )
                requireLayer(!roots.contains(await canonicalParent(name)), 'denied')
              if (write && method.startsWith('fs.'))
                requireLayer(!isInside(roots.root, name, 'linux'), 'denied')
              external = true
              continue
            }
            requireLayer(!legacy && !disallowed.test(method) && !external, 'denied')
            const lease = await roots.acquirePath(name, write)
            requireLayer(lease, 'denied')
            leases.push(lease)
            requireLayer(
              (!cwd || cwd === lease.cwd) &&
                (!base || base === lease.cwd) &&
                (!session || session.mount?.path === lease.cwd),
              'denied',
            )
            cwd = lease.cwd
            if (name === cwd && method.startsWith('fs.') && write) requireLayer(false, 'denied')
            if (write) {
              const b = roots.owner(cwd)
              if (b) this.layers.externalWrite(b)
            }
          }
        }
        requireLayer(!cwd || !external, 'denied')
        if (session && method.startsWith('media.'))
          requireLayer(cwd && cwd === session.mount?.path, 'denied')
        if (session && method === 'files.preview')
          leases.push(await roots.acquireRoot(session.sessionId, session.generation))
      }
      return await run()
    } finally {
      for (const lease of leases) lease.release()
    }
  }
}
