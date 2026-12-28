import { mountIdentity, type LayerTerminalRoots } from '@shared/layerfs-mount'
import { realpath, readFile } from 'node:fs/promises'
import { posix, win32 } from 'node:path'
import type { Platform } from '@shared/platform'

export type Canonicalize = (path: string) => Promise<string>

const nativeRealpath: Canonicalize = (path) => realpath(path)
const REALPATH_TIMEOUT_MS = 3000

/** How two canonical paths compare: case-insensitively on Windows, as they are on its volumes. */
export function pathKey(canonical: string, platform: Platform): string {
  return platform === 'win32' ? canonical.toLowerCase() : canonical
}

export interface ProjectMatch {
  projectPath: string // the path as the agent host knows it
  cwd: string // canonical, for the shell
}

interface ProjectTable {
  matches: Map<string, { project: ProjectMatch; index: number }>
  pending: number
  waiters: Set<() => void>
}

/**
 * The project folders a terminal may open in, from the list the agent host keeps. Paths are
 * compared after `path.resolve` and `realpath`, never as raw strings.
 */
export class ProjectRegistry {
  private layerRoot?: string
  private mounts = new Map<string, string>()
  private sessions = new Map<string, string | null>()

  managed(path: string): boolean {
    return !!this.layerRoot && (path === this.layerRoot || path.startsWith(this.layerRoot + '/'))
  }
  managedSession(id: string | null | undefined): boolean {
    return !!id && this.sessions.has(id)
  }
  revoked(path: string): boolean {
    return this.managed(path) && !this.mounts.has(path)
  }
  mountedFor(path: string, session: string): boolean {
    return this.managed(path) && this.mounts.has(path) && this.sessions.get(session) === path
  }
  compatible(path: string, session: string | null | undefined): boolean {
    return !this.managedSession(session) || this.sessions.get(session!) === path
  }

  async allowSpawn(path: string, session: string | null | undefined) {
    if (!this.compatible(path, session)) return false
    if (!this.managed(path)) return true
    const expected = this.mounts.get(path)
    if (!expected) return false
    const table = await readFile('/proc/self/mountinfo', 'utf8').catch(() => '')
    return (
      mountIdentity(table, path, process.getuid?.() ?? 0) === expected &&
      this.mounts.get(path) === expected
    )
  }

  private known: ProjectTable = { matches: new Map(), pending: 0, waiters: new Set() }

  constructor(
    private readonly platform: Platform,
    private readonly canonicalize: Canonicalize = nativeRealpath,
  ) {}

  set(paths: string[], layers?: LayerTerminalRoots): void {
    if (layers) this.layerRoot = layers.root
    this.mounts = new Map(layers?.mounts.map((m) => [m.cwd, m.identity]))
    this.sessions = new Map(layers?.sessions)
    const resolve = this.platform === 'win32' ? win32.resolve : posix.resolve
    const previous = this.known
    const known: ProjectTable = { matches: new Map(), pending: paths.length, waiters: new Set() }
    this.known = known
    for (const wake of previous.waiters) wake()
    for (const [index, projectPath] of paths.entries()) {
      void this.realpath(resolve(projectPath)).then((cwd) => {
        if (cwd !== null && (!this.managed(cwd) || (cwd === projectPath && this.mounts.has(cwd)))) {
          const key = pathKey(cwd, this.platform)
          if (index > (known.matches.get(key)?.index ?? -1)) {
            known.matches.set(key, { project: { projectPath, cwd }, index })
          }
        }
        known.pending--
        for (const wake of known.waiters) wake()
      })
    }
  }

  /** The known project a path names, or null when it cannot be resolved to one. */
  async match(path: string): Promise<ProjectMatch | null> {
    const paths = this.platform === 'win32' ? win32 : posix
    if (!paths.isAbsolute(path)) return null
    const cwd = await this.realpath(paths.resolve(path))
    if (cwd === null) return null
    const key = pathKey(cwd, this.platform)
    for (;;) {
      const known = this.known
      const project = known.matches.get(key)?.project
      if (project || known.pending === 0) return project ?? null
      await new Promise<void>((resolve) => {
        const wake = (): void => {
          if (this.known === known && known.pending > 0 && !known.matches.has(key)) return
          known.waiters.delete(wake)
          resolve()
        }
        known.waiters.add(wake)
      })
    }
  }

  isCurrent(project: ProjectMatch): boolean {
    return this.known.matches.get(pathKey(project.cwd, this.platform))?.project === project
  }

  /**
   * The canonical path of `folder`, relative to the project, when it is the project's folder or
   * one inside it after links are followed; null otherwise or when it does not exist.
   */
  async folderIn(project: ProjectMatch, folder: string): Promise<string | null> {
    const paths = this.platform === 'win32' ? win32 : posix
    const canonical = await this.realpath(paths.resolve(project.cwd, folder))
    if (canonical === null) return null
    const top = pathKey(project.cwd, this.platform)
    const key = pathKey(canonical, this.platform)
    const prefix = top.endsWith(paths.sep) ? top : top + paths.sep
    return key === top || key.startsWith(prefix) ? canonical : null
  }

  private async realpath(path: string): Promise<string | null> {
    let timer: ReturnType<typeof setTimeout> | undefined
    const timeout = new Promise<null>((resolve) => {
      timer = setTimeout(() => resolve(null), REALPATH_TIMEOUT_MS)
    })
    try {
      return await Promise.race([this.canonicalize(path), timeout])
    } catch {
      return null
    } finally {
      clearTimeout(timer)
    }
  }
}
