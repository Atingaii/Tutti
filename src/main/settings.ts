import { isRetiredHarness } from '@shared/agents'
import { randomInt } from 'node:crypto'
import { join } from 'node:path'
import { FIGMA_LOCAL_MCP_URL, FIGMA_MCP_ID, FIGMA_REMOTE_MCP_URL } from '@shared/marketplace'
import type { AddedAgent, OwnRelaySettings, SettingsFile } from '@shared/settings'
import { LEGACY_DEFAULT_STARTED_LIMITS } from '@shared/started-sessions'
import { HARNESS_IDS, isHarnessId, type AgentId, type HarnessId } from '@shared/thread'
import { parseSessionsFile, parseRoutinesFile } from '../agent-host/storage'
import { JsonFileWriter, quarantineFile, readJsonFile } from './json-file'
import { createLogger } from './log'
import {
  changedSections,
  mergeSettings,
  parseSettingsFile,
  SETTINGS_VERSION,
  type SettingsSection,
  validateSettingsPatch,
  withAddedAgent,
  withFirstStart,
  withAgentBinary,
  withAgentColor,
  withAgentSharedConfig,
  withDirectPort,
  withMovedAgent,
  withoutAgent,
  withRenamedAgent,
  withAllowedComputerApp,
  withInboxDir,
  withShellPath,
  withOwnRelay,
} from './settings-schema'

const log = createLogger('settings')

/** A port from the dynamic range, which no service registers, for direct connections. */
function randomDirectPort(): number {
  return randomInt(49152, 65536)
}

export type SettingsListener = (settings: SettingsFile, changed: Set<SettingsSection>) => void

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** Reads only Tutti's indexes; a failed read must never erase evidence of an agent's use. */
async function migrateAgentRegistration(
  settings: SettingsFile,
  userDataPath: string,
): Promise<void> {
  const used = new Set<HarnessId>()
  const keep = (id: AgentId | null): void => {
    if (isHarnessId(id) && !isRetiredHarness(id)) used.add(id)
  }
  keep(settings.general.defaultAgent)
  settings.mcp.kettu.off.forEach(keep)
  for (const id of HARNESS_IDS) {
    if (!isRetiredHarness(id) && settings.agents[id]?.configDir) used.add(id)
  }
  const readIndex = async (name: string): Promise<Record<string, unknown> | null> => {
    const file = join(userDataPath, 'state', name)
    const read = await readJsonFile(file)
    if (read.kind === 'missing') return null
    if (read.kind !== 'ok')
      throw new Error(`Cannot migrate agent registration: ${file}: ${read.reason}`)
    if (!isRecord(read.value) || read.value.version !== 1) {
      throw new Error(`Cannot migrate agent registration: ${file}: unsupported or malformed index`)
    }
    return read.value
  }
  for (const [name, parse] of [
    ['sessions.json', parseSessionsFile],
    ['routines.json', parseRoutinesFile],
  ] as const) {
    const raw = await readIndex(name)
    if (!raw) continue
    const parsed = parse(raw)
    if (typeof parsed === 'string')
      throw new Error(`Cannot migrate agent registration: ${name}: ${parsed}`)
    const records = 'sessions' in parsed ? parsed.sessions : parsed.routines
    records.forEach((record) => keep(record.agentId))
  }
  const options = await readIndex('agent-options.json')
  if (options) {
    if (!isRecord(options.agents))
      throw new Error(
        'Cannot migrate agent registration: agent-options.json: agents is not an object',
      )
    for (const [id, entry] of Object.entries(options.agents)) {
      if (!isRecord(entry))
        throw new Error(
          `Cannot migrate agent registration: agent-options.json: malformed entry ${id}`,
        )
      if (entry.remembered !== undefined && !isRecord(entry.remembered)) {
        throw new Error(
          `Cannot migrate agent registration: agent-options.json: malformed remembered options ${id}`,
        )
      }
      if (
        isHarnessId(id) &&
        !isRetiredHarness(id) &&
        isRecord(entry.remembered) &&
        Object.keys(entry.remembered).length > 0
      )
        used.add(id)
    }
  }
  for (const id of HARNESS_IDS) {
    const entry = settings.agents[id]
    if (entry?.enabled !== undefined) continue
    // Hiding belonged to the old always-registered default; an agent is now removed instead.
    if (entry) delete entry.hidden
    if (used.has(id)) settings.agents[id] = { ...entry, enabled: true }
    else if (entry && Object.keys(entry).length === 0) delete settings.agents[id]
  }
  settings.agentRegistrationVersion = 1
}

/** Inspect without migrating or quarantining. Offline CLI reads must leave the file untouched. */
export async function inspectSettingsFile(userDataPath: string) {
  const read = await readJsonFile(join(userDataPath, 'settings.json'))
  const loaded = parseSettingsFile(read.kind === 'ok' ? read.value : { version: SETTINGS_VERSION })
  let warning: string | null = null
  if (read.kind === 'unreadable') {
    warning = read.invalidJson ? 'Invalid JSON in settings.json' : 'Could not read settings.json'
  } else if (loaded.readOnly) {
    warning = 'A newer version of Tutti wrote settings.json'
  } else if (loaded.problems.length) {
    warning = 'Invalid settings in settings.json'
  }
  return { read, loaded, warning }
}

/** Owns settings.json: loaded at startup, validated on every change, written atomically. */
export class SettingsStore {
  private readonly listeners = new Set<SettingsListener>()
  private runtimePort?: number
  private runtimeWebAdmin?: boolean
  private retryLoad?: () => Promise<SettingsStore | null>
  private recovering: Promise<boolean> | null = null

  private constructor(
    private current: SettingsFile,
    private writer: JsonFileWriter | null,
    private saveRestriction: string | null = null,
  ) {}

  get cannotSaveReason(): string | null {
    return this.saveRestriction
  }

  get canRetryUnread(): boolean {
    return this.retryLoad !== undefined
  }

  static async load(
    userDataPath: string,
    options?: { preserveInvalid?: boolean },
  ): Promise<SettingsStore> {
    return this.loadInspected(userDataPath, await inspectSettingsFile(userDataPath), options)
  }

  private static async loadInspected(
    userDataPath: string,
    { read, loaded, warning }: Awaited<ReturnType<typeof inspectSettingsFile>>,
    options?: { preserveInvalid?: boolean },
  ): Promise<SettingsStore> {
    const path = join(userDataPath, 'settings.json')
    if (read.kind === 'missing') {
      return new SettingsStore(loaded.settings, writer(null))
    }
    if (read.kind === 'unreadable') loaded.problems.push(read.reason)
    // A file saved before the first start was recorded belongs to a host already set up by hand.
    const recorded = read.kind === 'ok' && isRecord(read.value) && 'initialSetup' in read.value
    if (!recorded) {
      loaded.settings.initialSetup = { done: true }
    }
    // Likewise a file from before the onboarding belongs to someone who already uses Tutti.
    if (!(read.kind === 'ok' && isRecord(read.value) && 'onboarding' in read.value)) {
      loaded.settings.onboarding = { done: true, step: 'welcome' }
    }
    // Direct connections now come on with remote access, so the same network is not routed through
    // the relay. Off was the old default, so a file from before turns them on once, whether remote
    // access is on now or later; the owner may turn them off again.
    const needsDirect = !(
      read.kind === 'ok' &&
      isRecord(read.value) &&
      read.value.remoteDirectVersion === 1
    )
    if (needsDirect) {
      if (!loaded.settings.remote.direct.enabled) {
        loaded.settings.remote.direct.enabled = true
        log.info('Turned direct connections on, which now come with remote access')
      }
      loaded.settings.remoteDirectVersion = 1
    }
    // A file that turns direct connections on by hand gets its port as a change would.
    const settings = withDirectPort(loaded.settings, randomDirectPort)
    if (
      warning &&
      (loaded.readOnly ||
        options?.preserveInvalid ||
        (read.kind === 'unreadable' && !read.invalidJson))
    ) {
      const reason = `${warning}. Changes cannot be saved.`
      log.warn(reason)
      const store = new SettingsStore(settings, null, reason)
      if (read.kind === 'unreadable' && !read.invalidJson) {
        store.retryLoad = async () => {
          const inspected = await inspectSettingsFile(userDataPath)
          if (inspected.read.kind !== 'ok' || inspected.warning) return null
          return this.loadInspected(userDataPath, inspected, options)
        }
      }
      return store
    }
    const savedMarker =
      read.kind === 'ok' && isRecord(read.value) ? read.value.agentRegistrationVersion : undefined
    // An unreadable file still has history to go on; one from a newer build is never rewritten.
    const needsRegistration = !loaded.readOnly && savedMarker === undefined
    if (needsRegistration) {
      try {
        await migrateAgentRegistration(settings, userDataPath)
      } catch (error) {
        // Keeping every harness is the safe side: an unreadable index must not drop a used agent.
        log.error('Could not read the history to register agents; keeping all harnesses', error)
        for (const id of HARNESS_IDS) {
          if (isRetiredHarness(id)) continue
          settings.agents[id] = { ...settings.agents[id], enabled: true }
        }
        settings.agentRegistrationVersion = 1
      }
    }
    // The Agents page no longer has a control for this, so a stored true would keep the account,
    // sharing and git names masked with no way to show them.
    const clearedHide = settings.privacy.hideAccount
    if (clearedHide) settings.privacy.hideAccount = false
    // 远程访问已取消单独的终端开关，旧配置中遗留的 false 在加载时统一迁移为 true
    const migratedTerminal = !settings.remote.terminal
    if (migratedTerminal) settings.remote.terminal = true
    // One-time migration: old default startedSessions limits (working: 3, reports: 10) become
    // unlimited (null) while preserving any user-customized values.
    const needsStartedSessionsMigration = !(
      read.kind === 'ok' &&
      isRecord(read.value) &&
      read.value.startedSessionsLimitsVersion === 1
    )
    if (needsStartedSessionsMigration) {
      if (settings.startedSessions.working === LEGACY_DEFAULT_STARTED_LIMITS.working) {
        settings.startedSessions.working = null
      }
      if (settings.startedSessions.reports === LEGACY_DEFAULT_STARTED_LIMITS.reports) {
        settings.startedSessions.reports = null
      }
      settings.startedSessionsLimitsVersion = 1
    }
    // Migrate previously installed curated Figma remote OAuth entries to Figma Desktop's local MCP
    // endpoint, because Figma's hosted DCR endpoint rejects non-allowlisted clients with HTTP 403.
    let migratedFigmaMcp = false
    for (const server of settings.marketplace.mcp) {
      if (
        server.id === FIGMA_MCP_ID &&
        server.source === 'registry' &&
        server.spec.type === 'http' &&
        server.spec.url === FIGMA_REMOTE_MCP_URL &&
        server.spec.oauth?.flow === 'browser' &&
        server.spec.headers.length === 0
      ) {
        server.spec = {
          type: 'http',
          transport: 'streamable-http',
          url: FIGMA_LOCAL_MCP_URL,
          headers: [],
        }
        migratedFigmaMcp = true
      }
    }
    if (loaded.problems.length > 0) {
      log.warn(`settings.json is invalid: ${loaded.problems.join('; ')}`)
      try {
        log.warn(`Moved the invalid file to ${await quarantineFile(path)}`)
      } catch (error) {
        log.error('Could not move the invalid settings.json aside', error)
        return new SettingsStore(
          settings,
          null,
          'Could not move the invalid settings.json aside. Changes cannot be saved.',
        )
      }
    }
    const store = new SettingsStore(
      settings,
      writer(loaded.problems.length === 0 && read.kind === 'ok' ? read.contents : null),
    )
    if (
      loaded.problems.length > 0 ||
      settings !== loaded.settings ||
      needsRegistration ||
      needsDirect ||
      clearedHide ||
      migratedTerminal ||
      needsStartedSessionsMigration ||
      migratedFigmaMcp
    ) {
      store.save()
    }
    if (needsRegistration) await store.flush()
    return store

    function writer(contents: Buffer | null): JsonFileWriter {
      return new JsonFileWriter(path, log, undefined, undefined, contents)
    }
  }

  /** Replaces a startup stand-in only after the original settings can be read and validated. */
  async retryUnread(prepare?: (loaded: SettingsStore) => void): Promise<boolean> {
    if (!this.retryLoad) return false
    this.recovering ??= this.retryLoad()
      .then((loaded) => {
        if (!loaded?.writer) return false
        const previous = this.get()
        prepare?.(loaded)
        this.current = loaded.current
        this.writer = loaded.writer
        this.saveRestriction = null
        this.retryLoad = undefined
        const current = this.get()
        this.notify(current, changedSections(previous, current))
        return true
      })
      .finally(() => {
        this.recovering = null
      })
    return this.recovering
  }

  /** Startup overrides are visible to the hosts, but only explicit changes reach the writer. */
  setStartupRemote(port: number | undefined, webAdmin: boolean | undefined): void {
    this.runtimePort = port
    this.runtimeWebAdmin = webAdmin
  }

  get(): SettingsFile {
    if (this.runtimePort === undefined && this.runtimeWebAdmin === undefined) return this.current
    const { remote } = this.current
    return {
      ...this.current,
      remote: {
        ...remote,
        webRemoteAdmin: this.runtimeWebAdmin ?? remote.webRemoteAdmin,
        direct: { ...remote.direct, port: this.runtimePort ?? remote.direct.port },
      },
    }
  }

  /**
   * Applies a patch from the renderer; throws a `SettingsError` and changes nothing if invalid.
   * Only the plugin service's own patch (`plugins`) may remove an item a plugin brought.
   */
  update(patch: unknown, options: { plugins?: boolean } = {}): SettingsFile {
    const validated = validateSettingsPatch(patch)
    const merged = mergeSettings(this.current, validated, options)
    const previous = this.get()
    if (validated.remote?.direct?.port !== undefined) this.runtimePort = undefined
    if (validated.remote?.webRemoteAdmin !== undefined) this.runtimeWebAdmin = undefined
    return this.replace(withDirectPort(merged, randomDirectPort), previous)
  }

  setAgentBinary(harnessId: HarnessId, binaryPath: string): SettingsFile {
    return this.replace(withAgentBinary(this.current, harnessId, binaryPath))
  }

  addAgent(agent: AddedAgent): SettingsFile {
    return this.replace(withAddedAgent(this.current, agent))
  }

  /** The agent host's first start found the programs of these harnesses. */
  firstStart(found: unknown): SettingsFile {
    return this.replace(withFirstStart(this.current, found))
  }

  renameAgent(agentId: AgentId, name: string): SettingsFile {
    return this.replace(withRenamedAgent(this.current, agentId, name))
  }

  colorAgent(agentId: unknown, color: unknown): SettingsFile {
    return this.replace(withAgentColor(this.current, agentId, color))
  }

  setAgentSharedConfig(agentId: unknown, sharedConfig: unknown): SettingsFile {
    return this.replace(withAgentSharedConfig(this.current, agentId, sharedConfig))
  }

  removeAgent(agentId: AgentId): SettingsFile {
    return this.replace(withoutAgent(this.current, agentId))
  }

  moveAgent(agentId: AgentId, configDir: string): SettingsFile {
    return this.replace(withMovedAgent(this.current, agentId, configDir))
  }

  /** The owner's own relay passed its check: save it and enable own relay independently. */
  useOwnRelay(own: OwnRelaySettings): SettingsFile {
    return this.replace(withOwnRelay(this.current, own))
  }

  setShellPath(shellPath: string): SettingsFile {
    return this.replace(withShellPath(this.current, shellPath))
  }

  setInboxDir(dir: string | null): SettingsFile {
    return this.replace(withInboxDir(this.current, dir))
  }

  /** A session's card allowed an app always. */
  allowComputerApp(app: unknown): SettingsFile {
    return this.replace(withAllowedComputerApp(this.current, app))
  }

  onChange(listener: SettingsListener): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  async assertFileUnchanged(): Promise<void> {
    await this.writer?.assertUnchanged()
  }

  async flush(options?: { throwOnError?: boolean }): Promise<void> {
    if (options?.throwOnError && this.cannotSaveReason) throw new Error(this.cannotSaveReason)
    await this.writer?.flush(options)
  }

  private replace(next: SettingsFile, previous = this.get()): SettingsFile {
    const hadOverrides = previous !== this.current
    const savedChanged = changedSections(this.current, next)
    if (savedChanged.size > 0) {
      this.current = next
      this.save()
    }
    const current = this.get()
    const changed = hadOverrides ? changedSections(previous, current) : savedChanged
    this.notify(current, changed)
    return current
  }

  private notify(current: SettingsFile, changed: Set<SettingsSection>): void {
    if (changed.size === 0) return
    for (const listener of this.listeners) {
      try {
        listener(current, changed)
      } catch (error) {
        log.error('A settings listener failed', error)
      }
    }
  }

  private save(): void {
    this.writer?.schedule(this.current)
  }
}
