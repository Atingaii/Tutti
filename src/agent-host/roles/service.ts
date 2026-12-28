// Tutti's own roles: the files of the plugins that are on and of the user's folder, read for the
// list and for the instructions a session starts with, whichever agent runs it.

import { createHash, randomUUID } from 'node:crypto'
import { parseDocument } from 'yaml'
import {
  readdir,
  readFile,
  stat,
  mkdir,
  open,
  link,
  lstat,
  writeFile,
  rename,
  unlink,
} from 'node:fs/promises'
import path from 'node:path'
import type { TuttiRole, RoleSuggests, RoleDraft } from '@shared/agent-host'
import type { MarketRoleItem } from '@shared/marketplace'
import { isRoleSlug, PLUGIN_ITEM_NAME, type PluginResource } from '@shared/plugins'
import { commandQualifier, type CommandOrigin } from '@shared/thread'
import { FRONT_MATTER, type CommandNeeds } from '../commands/format'
import { unmetNeeds, type KeptTool } from '../commands/service'
import { invalidParams, notFound } from '../errors'
import { listOf, t } from '../i18n'
import type { LogFn } from '../storage'
import { parseRole, ROLE_FILE_BYTES, type RoleDefinition } from './format'

/** What the user's roles folder is called in the data folder the Marketplace keeps. */
export const USER_ROLES_DIR = path.join('marketplace', 'roles')

export interface RolesDeps {
  userDataPath: string
  /** The roles of the plugins that are on, each with its file. */
  plugins(): Promise<PluginResource[]>
  /** The skills and MCP servers the Marketplace keeps. */
  kept(): { skills: readonly KeptTool[]; mcp: readonly KeptTool[] }
  log: LogFn
}

/** A role a session can start as. */
export interface FoundRole {
  ref: string
  title: string
  /** The instructions the agent is given. */
  instructions: string
  suggests: RoleSuggests
  needs: CommandNeeds
}

const revision = (source: string) => createHash('sha256').update(source).digest('hex')

interface Entry {
  version?: string
  name: string
  origin: CommandOrigin
  definition: RoleDefinition
  /** 角色定义所在的绝对文件路径。 */
  file: string
}

export class RolesService {
  constructor(private readonly deps: RolesDeps) {}

  /** Where the user's own roles are kept, one `.md` file each. */
  get userDir(): string {
    return path.join(this.deps.userDataPath, USER_ROLES_DIR)
  }

  /** Every role the files hold, the user's first, so a name they share goes to the user's. */
  private async entries(): Promise<Entry[]> {
    const [user, plugins] = await Promise.all([this.userEntries(), this.pluginEntries()])
    return [...user, ...plugins]
  }

  private parse(text: string, at: string): RoleDefinition | null {
    const parsed = parseRole(text)
    if (parsed.ok) return parsed.role
    this.deps.log('warn', `Left out the role ${at}: ${parsed.reason}`)
    return null
  }

  private async userEntries(): Promise<Entry[]> {
    let names: string[]
    try {
      if (!(await this.roleDirectory(false))) return []
      names = await readdir(this.userDir)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
        this.deps.log('warn', `Could not list the user's roles: ${(error as Error).message}`)
      }
      return []
    }
    const out: Entry[] = []
    for (const file of names.sort()) {
      if (!file.endsWith('.md') || file.startsWith('.')) continue
      const name = file.slice(0, -'.md'.length)
      if (!PLUGIN_ITEM_NAME.test(name)) continue
      const filePath = path.join(this.userDir, file)
      const info = await lstat(filePath).catch(() => null)
      if (!info?.isFile() || info.nlink !== 1 || info.size > ROLE_FILE_BYTES) continue
      const text = await this.readFile(filePath)
      const definition = text === null ? null : this.parse(text, file)
      if (definition && text !== null)
        out.push({
          name,
          origin: { kind: 'user' },
          definition,
          file: filePath,
          version: revision(text),
        })
    }
    return out
  }

  private async pluginEntries(): Promise<Entry[]> {
    const out: Entry[] = []
    const resources = [...(await this.deps.plugins())].sort(
      (a, b) => a.pluginName.localeCompare(b.pluginName) || a.name.localeCompare(b.name),
    )
    for (const resource of resources) {
      const text = await this.readFile(resource.file)
      const definition =
        text === null ? null : this.parse(text, `${resource.pluginName}:${resource.name}`)
      if (!definition) continue
      out.push({
        name: resource.name,
        origin: {
          kind: 'plugin',
          id: resource.pluginId,
          name: resource.pluginName,
          title: resource.plugin,
        },
        definition,
        file: resource.file,
      })
    }
    return out
  }

  /** A file's text, or null when it cannot be read or is larger than a role may be. */
  private async readFile(file: string): Promise<string | null> {
    try {
      if ((await stat(file)).size > ROLE_FILE_BYTES) {
        this.deps.log('warn', `Left out the role ${file}: it is larger than a role may be`)
        return null
      }
      return await readFile(file, 'utf8')
    } catch (error) {
      this.deps.log('warn', `Could not read the role ${file}: ${(error as Error).message}`)
      return null
    }
  }

  /** A role's reference: its name, qualified where another role has the same one. */
  private refOf(entry: Entry, all: readonly Entry[]): string {
    const shared = all.filter((other) => other.name === entry.name).length > 1
    return shared ? `${commandQualifier(entry.origin)}:${entry.name}` : entry.name
  }

  private describe(entry: Entry, all: readonly Entry[]): TuttiRole {
    return {
      ref: this.refOf(entry, all),
      title: entry.definition.title ?? entry.name,
      description: entry.definition.description,
      suggests: entry.definition.suggests,
      origin: entry.origin,
    }
  }

  /** The roles for New session and the tools. */
  async list(): Promise<TuttiRole[]> {
    const all = await this.entries()
    return all.map((entry) => ({
      ...this.describe(entry, all),
      ...(entry.version ? { version: entry.version } : {}),
    }))
  }

  /** 为 Marketplace 返回包含来源与本地文件路径的自定义角色列表。 */
  async listDetailed(): Promise<MarketRoleItem[]> {
    const all = await this.entries()
    return all.map((entry) => {
      const suggestsText = [
        entry.definition.suggests.agent,
        entry.definition.suggests.model,
        entry.definition.suggests.effort,
      ]
        .filter(Boolean)
        .join(' · ')
      return {
        name: this.refOf(entry, all),
        title: entry.definition.title ?? entry.name,
        description: entry.definition.description,
        ...(suggestsText ? { suggests: suggestsText } : {}),
        origin: entry.origin.kind === 'plugin' ? 'plugin' : 'user',
        ...(entry.origin.kind === 'plugin' ? { pluginId: entry.origin.id } : {}),
        file: entry.file,
        needs: entry.definition.needs,
        ...(entry.version ? { version: entry.version } : {}),
      }
    })
  }

  /** The role a reference names, the user's first when two share a name. */
  private async lookup(ref: string): Promise<{ entry: Entry; all: Entry[] } | null> {
    const all = await this.entries()
    const colon = ref.indexOf(':')
    const qualifier = colon > 0 ? ref.slice(0, colon) : null
    const name = colon > 0 ? ref.slice(colon + 1) : ref
    const entry = all.find(
      (item) =>
        item.name === name && (qualifier === null || commandQualifier(item.origin) === qualifier),
    )
    return entry ? { entry, all } : null
  }

  private async roleDirectory(create: boolean): Promise<boolean> {
    for (const dir of [path.dirname(this.userDir), this.userDir]) {
      if (create)
        await mkdir(dir, { mode: 0o700 }).catch((e: NodeJS.ErrnoException) => {
          if (e.code !== 'EEXIST') throw e
        })
      const info = await lstat(dir).catch((e: NodeJS.ErrnoException) => {
        if (e.code !== 'ENOENT') throw e
        return null
      })
      if (!info?.isDirectory()) return false
    }
    return true
  }

  async read(ref: string): Promise<RoleDraft> {
    const found = await this.lookup(ref)
    if (!found) throw invalidParams('This role is no longer available.')
    const { name, definition, version } = found.entry
    return {
      slug: name,
      ...(version ? { version } : {}),
      ...definition,
      title: definition.title ?? name,
    }
  }

  private readonly editing = new Set<string>()

  private async change(
    slug: string,
    version: string | undefined,
    apply: (before: string) => string | null,
  ) {
    if (!isRoleSlug(slug)) throw invalidParams('Invalid role file name.')
    const key = slug.toLowerCase()
    if (this.editing.has(key)) throw invalidParams('The role is being updated.')
    this.editing.add(key)
    try {
      if (!(await this.roleDirectory(version === undefined)))
        throw invalidParams('Select a regular role directory.')
      const file = path.join(this.userDir, slug + '.md')
      const readCurrent = async () => {
        const info = await lstat(file)
        if (!info.isFile() || info.nlink !== 1 || info.size > ROLE_FILE_BYTES)
          throw invalidParams('Select a regular role file.')
        const text = await readFile(file, 'utf8')
        if (revision(text) !== version || !parseRole(text).ok)
          throw invalidParams('The role changed. Reload it before saving.')
        return { text, mode: info.mode & 0o777 }
      }
      const before = version === undefined ? null : await readCurrent()
      const next = apply(before?.text ?? '')
      if (next === null) {
        if (!version) throw invalidParams('A role revision is required.')
        await unlink(file)
        return
      }
      if (Buffer.byteLength(next) > ROLE_FILE_BYTES || !parseRole(next).ok)
        throw invalidParams('Invalid or oversized role.')
      const temp = path.join(this.userDir, '.' + randomUUID() + '.tmp')
      const handle = await open(temp, 'wx', before?.mode ?? 0o600)
      try {
        try {
          await handle.writeFile(next)
        } finally {
          await handle.close()
        }
        if (before) {
          await readCurrent()
          await rename(temp, file)
        } else {
          // Publish complete files without replacing an existing role or following a link.
          try {
            await link(temp, file)
          } catch (e) {
            const code = (e as NodeJS.ErrnoException).code
            if (code === 'EEXIST') throw invalidParams('A role with this name already exists.')
            if (!['EPERM', 'ENOSYS', 'EOPNOTSUPP', 'ENOTSUP'].includes(code ?? '')) throw e
            await writeFile(file, next, { flag: 'wx', mode: 0o600 })
          }
        }
      } finally {
        await unlink(temp).catch(() => {})
      }
    } finally {
      this.editing.delete(key)
    }
  }

  async delete(slug: string, version: string): Promise<void> {
    if (!version) throw invalidParams('A role revision is required.')
    await this.change(slug, version, () => null)
  }

  async save(draft: RoleDraft): Promise<void> {
    await this.change(draft.slug, draft.version, (current) =>
      this.compose(current, draft.needs, draft),
    )
  }

  async updateTools(ref: string, version: string, needs: CommandNeeds): Promise<void> {
    const found = await this.lookup(ref)
    if (!found || found.entry.origin.kind !== 'user' || !version)
      throw invalidParams('Select an editable user role.')
    await this.change(found.entry.name, version, (current) => this.compose(current, needs))
  }

  private compose(current: string, needs: CommandNeeds, draft?: RoleDraft): string {
    const previous = parseRole(current)
    const kept = this.deps.kept()
    const front = FRONT_MATTER.exec(current)
    const doc = parseDocument(front?.[1] ?? '')
    if (doc.errors.length) throw invalidParams('Invalid role metadata.')
    for (const key of ['mcp', 'skills'] as const) {
      const known = previous.ok ? previous.role.needs[key] : []
      if (
        needs[key].some(
          (name) => !known.includes(name) && !kept[key].some((t) => t.on && t.name === name),
        )
      )
        throw invalidParams('Select an enabled tool.')
      if (needs[key].length) doc.set(key, needs[key])
      else if (doc.has(key)) doc.delete(key)
    }
    const ending = current.includes('\r\n') ? '\r\n' : '\n'
    let body = current.slice(front?.[0].length ?? 0)
    if (draft) {
      const fields = {
        name: draft.title,
        description: draft.description,
        agent: draft.suggests.agent,
        model: draft.suggests.model,
        effort: draft.suggests.effort,
      }
      for (const [key, value] of Object.entries(fields)) {
        if (value) doc.set(key, value)
        else if (doc.has(key)) doc.delete(key)
      }
      if (!previous.ok || previous.role.body !== draft.body)
        body = draft.body.trim().replace(/\r?\n/g, ending) + ending
    }
    const meta = doc.contents === null ? '' : doc.toString().replace(/\r?\n/g, ending)
    const next = '---' + ending + meta + '---' + ending + body
    const parsed = parseRole(next)
    const expected = draft?.body.trim() ?? (previous.ok ? previous.role.body : null)
    if (!parsed.ok || parsed.role.body !== expected)
      throw invalidParams('Could not preserve the role instructions.')
    return next
  }

  /** What a reference names, without its instructions; null when no role has it. */
  async get(ref: string): Promise<TuttiRole | null> {
    const found = await this.lookup(ref)
    return found ? this.describe(found.entry, found.all) : null
  }

  /** The role a reference names with its instructions, or null when no role has it. */
  async find(ref: string): Promise<FoundRole | null> {
    const found = await this.lookup(ref)
    if (!found) return null
    const { entry, all } = found
    const { definition } = entry
    return {
      ref: this.refOf(entry, all),
      title: definition.title ?? entry.name,
      instructions: definition.body,
      suggests: definition.suggests,
      needs: definition.needs,
    }
  }

  /**
   * The role a session starts as. Throws when none matches, or when a skill or MCP server it
   * names is not installed or is turned off, so the session is not started without them.
   */
  async resolve(ref: string): Promise<FoundRole> {
    const found = await this.find(ref)
    if (!found) throw notFound(t('roles.unknown', { role: ref }))
    const unmet = unmetNeeds(this.deps.kept(), found.needs)
    if (unmet.length > 0) {
      throw invalidParams(t('roles.notStarted', { role: found.title, items: listOf(unmet) }))
    }
    return found
  }
}
