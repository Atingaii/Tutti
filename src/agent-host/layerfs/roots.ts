import { realpath } from 'node:fs/promises'
import { dirname, resolve } from 'node:path'
import type { LayerSummary } from '@shared/layerfs'
import { isInside } from '../paths'
import { actualMount } from './environment'
import { requireLayer } from './failure'
import type { Binding, LayerIndex } from './index'

// The symbol follows internal record spreads. It is never a JSON field or an RPC parameter.
const layer = Symbol('managed workspace')
type Managed = { [layer]?: Binding }

export function bindWorkspace(record: object, binding: Binding) {
  Object.defineProperty(record, layer, { value: binding, enumerable: true })
}
export function bindingOf(record: object) {
  return (record as Managed)[layer]
}
export function mountedFolder(binding: Binding) {
  return binding.phase === 'ready' ? (binding.mount?.path ?? null) : null
}
export function managedRoot(record: object) {
  const binding = bindingOf(record)
  if (!binding) return undefined
  const cwd = mountedFolder(binding)
  requireLayer(cwd, binding.reason ?? 'mount')
  return cwd
}
export function viewOf(b: Binding): LayerSummary {
  const saved = b.checkpoints.at(-1)
  const status = {
    generation: b.generation,
    gitBaseOid: b.source.oid,
    gitBranch: b.gitBranch,
    checkpoint: saved?.commit,
    savedAt: saved?.savedAt,
    fsDirty: b.changed,
    gitDirty: b.gitDirty,
    gitHead: b.gitHead,
    autoSave: b.autoSave,
    reason: b.reason,
    deliveredBranch: b.delivered,
    ...(b.stage === 'uncertain' ? { dispatchPending: true as const } : {}),
  }
  const cwd = mountedFolder(b)
  if (cwd) return { ...status, phase: 'ready', cwd }
  return { ...status, phase: b.phase === 'ready' ? 'broken' : b.phase }
}

export interface RootLease {
  cwd: string
  folders: [string]
  extraRoots: []
  generation: number
  release: () => void
}

export class LayerRoots {
  private readonly active = new Map<string, number>()
  private readonly paths = new Map<string, Binding>()
  constructor(
    readonly root: string,
    private readonly index: LayerIndex,
    private readonly lost: (b: Binding) => void,
  ) {}
  publish(b: Binding) {
    if (b.mount) {
      if (b.phase === 'ready') this.paths.set(b.mount.path, b)
      else this.paths.delete(b.mount.path)
    }
  }
  get folders() {
    return [...this.paths].filter(([, b]) => b.phase === 'ready').map(([path]) => path)
  }
  get registered() {
    return this.paths.size > 0
  }
  busy(b: Binding) {
    return this.active.has(b.bindingId)
  }
  contains(path: string) {
    return path === this.root || isInside(path, this.root, 'linux')
  }
  /** A generation has a unique, never reused path. An earlier path fails even after restart. */
  owner(path: string) {
    const name = resolve(path)
    if (!this.contains(name)) return undefined
    for (const [cwd, b] of this.paths) {
      if (name === cwd || isInside(name, cwd, 'linux')) {
        requireLayer(b.phase === 'ready' && b.mount?.path === cwd, 'stale')
        return b
      }
    }
    requireLayer(false, 'mount')
  }
  async acquireRoot(id: string, generation: number, write = false): Promise<RootLease> {
    const b = this.index.binding(id)
    requireLayer(b && b.generation === generation, 'stale')
    requireLayer(!this.index.broken && b.phase === 'ready' && b.mount, 'mount')
    const mount = b.mount
    const key = b.bindingId
    this.active.set(key, (this.active.get(key) ?? 0) + 1)
    let released = false
    const release = () => {
      if (released) return
      released = true
      const remaining = (this.active.get(key) ?? 1) - 1
      if (remaining <= 0) this.active.delete(key)
      else this.active.set(key, remaining)
    }
    try {
      if ((await actualMount(mount.path)) !== mount.identity) {
        this.lost(b)
        requireLayer(false, 'mount')
      }
      requireLayer(b.phase === 'ready' && b.mount === mount && b.generation === generation, 'stale')
      if (write) b.changed = 'unknown'
      return { cwd: mount.path, folders: [mount.path], extraRoots: [], generation, release }
    } catch (error) {
      release()
      throw error
    }
  }
  async acquirePath(path: string, write = false) {
    const b = this.owner(path)
    if (!b) return
    const lease = await this.acquireRoot(b.sessionId, b.generation, write)
    try {
      let cursor = resolve(path)
      while (cursor !== lease.cwd) {
        const resolved = await realpath(cursor).catch((error: NodeJS.ErrnoException) => {
          if (error.code !== 'ENOENT') throw error
          return null
        })
        if (resolved !== null) {
          requireLayer(isInside(resolved, lease.cwd, 'linux'), 'denied')
          break
        }
        cursor = dirname(cursor)
        requireLayer(cursor === lease.cwd || isInside(cursor, lease.cwd, 'linux'), 'denied')
      }
      return lease
    } catch (error) {
      lease.release()
      throw error
    }
  }
}
