// Project and session paths are canonical and include the computer ID on remote hosts.
import type { Project, SessionSummary } from './agent-host'

const HOST_PATH_PREFIX = 'kettu-host:'
const QUALIFIED_HOST_PATH = /^kettu-host:([0-9a-f]{32}):([\s\S]*)$/

export function defaultHostOfPath(path: string): string | null {
  return path.startsWith(HOST_PATH_PREFIX) ? (QUALIFIED_HOST_PATH.exec(path)?.[1] ?? null) : null
}

/** All source folders associated with a project, primary folder first. */
export function projectFolders(project: Pick<Project, 'path' | 'folders'>): string[] {
  return project.folders && project.folders.length > 0 ? project.folders : [project.path]
}

/** Whether `folderPath` is the project's primary path or one of its additional source folders. */
export function projectOwnsPath(
  project: Pick<Project, 'path' | 'folders'>,
  folderPath: string,
): boolean {
  return project.path === folderPath || (project.folders?.includes(folderPath) ?? false)
}

interface ProjectPathIndex {
  byPrimary: Map<string, Project>
  byFolder: Map<string, Project>
}

const projectPathIndexes = new WeakMap<readonly Project[], ProjectPathIndex>()

function projectPathIndexOf(projects: readonly Project[]): ProjectPathIndex {
  let index = projectPathIndexes.get(projects)
  if (index) return index
  const byPrimary = new Map<string, Project>()
  const byFolder = new Map<string, Project>()
  for (const p of projects) {
    if (!byPrimary.has(p.path)) byPrimary.set(p.path, p)
    if (p.folders) {
      for (const folder of p.folders) {
        if (!byFolder.has(folder)) byFolder.set(folder, p)
      }
    }
  }
  index = { byPrimary, byFolder }
  projectPathIndexes.set(projects, index)
  return index
}

/** Finds the project that directly owns `folderPath` (primary path preferred, then additional). */
export function findProjectForPath(
  projects: readonly Project[],
  folderPath: string,
  within?: string,
): Project | undefined {
  if (projects.length === 0) return undefined
  const { byPrimary, byFolder } = projectPathIndexOf(projects)
  const owner = within ? byPrimary.get(within) : undefined
  if (owner && projectOwnsPath(owner, folderPath)) return owner
  return byPrimary.get(folderPath) ?? byFolder.get(folderPath)
}

/** Finds the project a session belongs to, preserving association after secondary folder removal. */
export function findProjectForSession(
  projects: readonly Project[],
  session: Pick<SessionSummary, 'projectPath' | 'projectOwner'>,
): Project | undefined {
  if (projects.length === 0) return undefined
  const { projectPath, projectOwner } = session
  return (
    findProjectForPath(projects, projectPath, projectOwner) ??
    (projectOwner && defaultHostOfPath(projectOwner) === defaultHostOfPath(projectPath)
      ? projectPathIndexOf(projects).byPrimary.get(projectOwner)
      : undefined)
  )
}

/** Tasks have no session owner. List them once. */
export function ownedProjectFolders(project: Project, projects: readonly Project[]): string[] {
  return projectFolders(project).filter(
    (folder) =>
      folder === project.path || findProjectForPath(projects, folder)?.path === project.path,
  )
}
