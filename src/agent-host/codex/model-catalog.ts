// Read only the catalog the installed Codex uses. Never replace a user catalog.
import { mkdir, readFile } from 'node:fs/promises'
import path from 'node:path'
import type { Platform } from '@shared/platform'
import { runProgram, type ProgramOptions, type ProgramRun } from '../adapter-install'
import { deleteEnv, type Env } from '../find-command'
export interface CodexProgram {
  command: string
  env: Env
  platform: Platform
  /** Tests pass their own. */
  run?(options: ProgramOptions): Promise<ProgramRun>
}

export interface CatalogModel {
  slug: string
  context_window?: number | null
  max_context_window?: number | null
  effective_context_window_percent?: number
  [field: string]: unknown
}

const TIMEOUT_MS = 10_000
/** Kettu's folder for the catalogs a `config.toml` names, by which they are told from the user's. */
export const CODEX_CATALOG_FOLDER = 'codex-model-catalogs'

export function isKettuCatalog(value: unknown): value is string {
  return typeof value === 'string' && value.split(/[\\/]/).at(-2) === CODEX_CATALOG_FOLDER
}

function longestPrefix(slug: string, models: readonly CatalogModel[]): CatalogModel | null {
  let best: CatalogModel | null = null
  for (const model of models) {
    if (slug.startsWith(model.slug) && model.slug.length > (best?.slug.length ?? 0)) best = model
  }
  return best
}

/** The model whose metadata Codex takes for `slug`: `gpt-5.5` also for `openai/gpt-5.5-latest`. */
export function knownModel(slug: string, models: readonly CatalogModel[]): CatalogModel | null {
  const suffix = /^[A-Za-z0-9_-]+\/([^/]+)$/.exec(slug)?.[1]
  return longestPrefix(slug, models) ?? (suffix ? longestPrefix(suffix, models) : null)
}

export function parseCatalog(text: string): CatalogModel[] | null {
  try {
    const { models } = JSON.parse(text) as { models?: unknown }
    const valid =
      Array.isArray(models) &&
      models.length > 0 &&
      models.every((model) => typeof (model as CatalogModel | null)?.slug === 'string')
    return valid ? (models as CatalogModel[]) : null
  } catch {
    return null
  }
}

/** The models of the catalog at `file`, which replace Codex's own; null for none that is valid. */
export async function readCatalog(file: string | null): Promise<CatalogModel[] | null> {
  return file ? parseCatalog(await readFile(file, 'utf8').catch(() => '')) : null
}

/** `codex debug models` in a home of its own, which has none of the user's configuration. */
async function listModels(
  codex: CodexProgram,
  home: string,
  args: readonly string[] = [],
): Promise<CatalogModel[] | null> {
  const env: Env = { ...codex.env }
  deleteEnv(env, 'CODEX_HOME', codex.platform)
  const run = await (codex.run ?? runProgram)({
    program: codex.command,
    args: ['debug', 'models', ...args],
    cwd: home,
    env: { ...env, CODEX_HOME: home },
    platform: codex.platform,
    timeoutMs: TIMEOUT_MS,
  })
  return run.code === 0 ? parseCatalog(run.stdout) : null
}

/** The models Codex brings with it; null for a version that cannot list them. */
export async function bundledModels(
  codex: CodexProgram,
  folder: string,
): Promise<CatalogModel[] | null> {
  const home = path.join(folder, 'home')
  await mkdir(home, { recursive: true, mode: 0o700 })
  return listModels(codex, home, ['--bundled'])
}
