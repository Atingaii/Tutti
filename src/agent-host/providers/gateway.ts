// An agent's own gateway is independent of the providers a session can explicitly select.
import { createHash } from 'node:crypto'
import { stat } from 'node:fs/promises'
import path from 'node:path'
import { providerModelEffortLevels } from '@shared/agent-providers'
import { canonicalClaudeModel } from '@shared/agents'
import {
  PROVIDER_MAX_MODELS,
  PROVIDER_MAX_MODEL_ID_CHARS,
  type ProviderDiscoveredModel,
} from '@shared/providers'
import { claudeGatewayAddress, effectiveClaudeEnv, mergeClaudeSettings } from '../claude/reports'
import type { ModelInfo } from '../claude/sdk'
import { configuredCodexAccount } from '../codex/account'
import { isOfficialOpenAIEndpoint, readCodexConfig } from '../codex/originator'
import type { Model } from '../codex/protocol'
import { getEnv } from '../find-command'
import type { Fetch } from '../proxy-fetch'
import { isObject, readSettings } from '../settings-file'
import { codexProviderSettings, terminalConfigPath, type TerminalConfigContext } from './adapters'
import { parseAnthropicCustomHeaders, sanitizeCustomHeaders } from './backup'
import { fetchProviderModels, type ProbeProviderOptions } from './probe'

interface Choice {
  id: string
  name?: string
  description?: string
}

export interface GatewayList {
  configured: readonly Choice[]
  discovered: readonly ProviderDiscoveredModel[]
  complete: boolean
}

const FRESH_MS = 30_000
const FIRST_LIST_MS = 4_000
const MAX_CATALOG_BYTES = 8 * 1024 * 1024

type Context = TerminalConfigContext & { fetch: Fetch; now?: () => number }
type Gateway = { configured: Choice[]; request: ProbeProviderOptions }

const text = (value: unknown): string | undefined =>
  typeof value === 'string' && value.trim() ? value.trim() : undefined

function address(raw: string | null | undefined): string | null {
  const url = raw && URL.parse(raw)
  if (
    !url ||
    url.username ||
    url.password ||
    url.hash ||
    !['http:', 'https:'].includes(url.protocol)
  )
    return null
  return url.href.replace(/\/+$/, '')
}

function add(rows: Choice[], raw: unknown, label?: unknown, detail?: unknown): void {
  const id = text(raw)
  if (
    !id ||
    /\s|\0/.test(id) ||
    id.length > PROVIDER_MAX_MODEL_ID_CHARS ||
    rows.length >= PROVIDER_MAX_MODELS
  )
    return
  if (rows.some((row) => row.id === id)) return
  const name = text(label)
  const description = text(detail)
  rows.push({ id, ...(name ? { name } : {}), ...(description ? { description } : {}) })
}

async function claudeGateway(
  { env, platform, configDir }: Context,
  file: string,
  target: string,
): Promise<Gateway | null> {
  const p = platform === 'win32' ? path.win32 : path.posix
  const [user, local] = await Promise.all([
    readSettings(file),
    readSettings(p.join(p.dirname(file), 'settings.local.json')),
  ])
  const settings = mergeClaudeSettings(user, local)
  const value = (name: string) => effectiveClaudeEnv(env, settings, name, platform)
  const baseUrl = address(claudeGatewayAddress(env, settings, platform))
  if (!baseUrl || baseUrl !== address(target)) return null

  // A local override can change the destination. Never carry an inherited credential to it.
  const source = [local, user].find(
    (layer) => address(effectiveClaudeEnv({}, layer, 'ANTHROPIC_BASE_URL', platform)) === baseUrl,
  )
  if (!source && configDir) return null
  const credential = (name: string) => {
    const own = source
      ? effectiveClaudeEnv({}, source, name, platform)
      : text(getEnv(env, name, platform))
    return own && own === value(name) ? own : null
  }
  const token = credential('ANTHROPIC_AUTH_TOKEN')
  const key = credential('ANTHROPIC_API_KEY')
  const headers = parseAnthropicCustomHeaders(credential('ANTHROPIC_CUSTOM_HEADERS'))
  if (!token && !key && !Object.keys(headers).length) return null
  const configured: Choice[] = []
  const picker = settings.modelPicker
  if (isObject(picker) && Array.isArray(picker.options)) {
    for (const option of picker.options) {
      if (isObject(option)) add(configured, option.model, option.label, option.description)
    }
  }
  add(configured, settings.model)
  for (const variable of [
    'ANTHROPIC_MODEL',
    'ANTHROPIC_DEFAULT_FABLE_MODEL',
    'ANTHROPIC_DEFAULT_OPUS_MODEL',
    'ANTHROPIC_DEFAULT_SONNET_MODEL',
    'ANTHROPIC_DEFAULT_HAIKU_MODEL',
    'ANTHROPIC_SMALL_FAST_MODEL',
    'ANTHROPIC_CUSTOM_MODEL_OPTION',
    'CLAUDE_CODE_SUBAGENT_MODEL',
  ])
    add(configured, value(variable))
  return {
    configured,
    request: {
      endpoints: { anthropic: baseUrl },
      apiKey: token ?? key,
      authKind: token ? 'bearer' : key ? 'x-api-key' : 'none',
      headers,
    },
  }
}

async function codexGateway(
  { env, platform }: Context,
  file: string,
  target: string,
): Promise<Gateway | null> {
  const config = await readCodexConfig(file)
  const { id, catalog, model: pinned } = codexProviderSettings(config)
  if (!id || id !== target || id === 'openai' || id.startsWith('kettu_')) return null
  if (configuredCodexAccount(config)?.kind !== 'gateway') return null
  const entry = isObject(config.model_providers) && config.model_providers[id]
  if (!isObject(entry)) return null
  const baseUrl = address(text(entry.base_url))
  if (!baseUrl || isOfficialOpenAIEndpoint(baseUrl)) return null

  // Only the credentials named by this provider. Never fall back to the user's signed-in account.
  const variable = text(entry.env_key)
  const key =
    text(entry.experimental_bearer_token) ?? (variable && text(getEnv(env, variable, platform)))
  if (variable && !key) return null
  const headers: Record<string, string> = {}
  for (const source of ['http_headers', 'env_http_headers'] as const) {
    const table = entry[source]
    if (!isObject(table)) continue
    for (const [name, raw] of Object.entries(table)) {
      const value = text(raw)
      const header = source === 'http_headers' ? value : value && text(getEnv(env, value, platform))
      if (header) headers[name] = header
    }
  }

  const configured: Choice[] = []
  if (catalog) {
    const p = platform === 'win32' ? path.win32 : path.posix
    const location = p.resolve(p.dirname(file), catalog)
    const info = await stat(location).catch(() => null)
    if (info?.isFile() && info.size <= MAX_CATALOG_BYTES) {
      const contents = await readSettings(location).catch(() => null)
      if (Array.isArray(contents?.models)) {
        for (const model of contents.models) {
          if (isObject(model) && model.visibility === 'list')
            add(configured, model.slug, model.display_name, model.description)
        }
      }
    }
  }
  add(configured, pinned)
  return {
    configured,
    request: {
      endpoints: entry.wire_api === 'chat' ? { chat: baseUrl } : { responses: baseUrl },
      authKind: key ? 'bearer' : 'none',
      apiKey: key ?? null,
      headers: sanitizeCustomHeaders(headers),
    },
  }
}

/** One cache per running agent, scoped to its exact endpoint, headers and credential. */
export function gatewayReader(context: Context): (target: string) => Promise<GatewayList | null> {
  const now = context.now ?? Date.now
  const file = terminalConfigPath(context)
  const resolve = context.harnessId === 'claude-code' ? claudeGateway : codexGateway
  let cache:
    | {
        key: string
        checked: number
        models: readonly ProviderDiscoveredModel[]
        pending?: Promise<void>
        complete: boolean
      }
    | undefined

  return async (target) => {
    if (!file) return null
    const gateway = await resolve(context, file, target).catch(() => null)
    if (!gateway) return null
    const { request, configured } = gateway
    const key = createHash('sha256')
      .update(JSON.stringify([target, request]))
      .digest('hex')
    if (cache?.key !== key) cache = { key, checked: -Infinity, models: [], complete: false }
    const current = cache
    if (!current.pending && now() - current.checked >= FRESH_MS) {
      current.checked = now()
      current.complete = false
      current.pending = fetchProviderModels({
        ...request,
        fetch: context.fetch,
        timeoutMs: FIRST_LIST_MS,
      })
        .then((result) => {
          if (result.outcome !== 'ok' || !result.models.length) return
          current.complete =
            result.modelsComplete !== false && result.models.length <= PROVIDER_MAX_MODELS
          const models = new Map((current.complete ? [] : current.models).map((m) => [m.id, m]))
          for (const model of result.models) models.set(model.id, model)
          current.models = [...models.values()].slice(0, PROVIDER_MAX_MODELS)
        })
        .catch(() => {})
        .finally(() => {
          current.pending = undefined
        })
    }
    await current.pending
    if (current !== cache) return null
    return { configured, discovered: current.models, complete: current.complete }
  }
}

/** Explicit choices come first. A missing or incomplete answer cannot narrow the native menu. */
export function claudeModelsOn(own: ModelInfo[], gateway?: GatewayList | null): ModelInfo[] {
  if (!gateway) return own
  const rows = new Map<string, ModelInfo>()
  const known = new Map(own.map((model) => [model.value, model]))
  const standard = known.get('default')
  if (standard) rows.set(standard.value, standard)
  const listed = new Map(gateway.discovered.map((model) => [model.id, model]))
  const aliases = own.filter(
    (model) =>
      model.value !== 'default' && model.resolvedModel && model.resolvedModel !== model.value,
  )
  const addChoice = (choice: Choice) => {
    if (rows.has(choice.id)) return
    const model = known.get(choice.id)
    const remote = listed.get(choice.id)
    const levels = providerModelEffortLevels('claude-code', remote ?? choice)
    rows.set(choice.id, {
      ...(model ?? { supportsEffort: !!levels.length, supportedEffortLevels: levels }),
      value: choice.id,
      displayName: choice.name ?? model?.displayName ?? remote?.name ?? choice.id,
      description: choice.description ?? model?.description ?? '',
    })
  }
  for (const choice of gateway.configured) addChoice(choice)
  if (!gateway.complete) {
    for (const model of own) if (!rows.has(model.value)) rows.set(model.value, model)
  }
  for (const remote of listed.values()) {
    const matches = aliases.filter(
      (alias) => canonicalClaudeModel(alias.resolvedModel!) === canonicalClaudeModel(remote.id),
    )
    if (matches.length) {
      for (const alias of matches) addChoice({ id: alias.value })
    } else addChoice(remote)
  }
  return [...rows.values()]
}

export function codexModelsOn(own: readonly Model[], gateway: GatewayList): Model[] {
  const rows = new Map<string, Model>()
  const known = new Map(own.map((model) => [model.id, model]))
  const listed = new Map(gateway.discovered.map((model) => [model.id, model]))
  for (const choice of [...gateway.configured, ...gateway.discovered]) {
    if (rows.has(choice.id)) continue
    const model = known.get(choice.id)
    const remote = listed.get(choice.id)
    const levels = providerModelEffortLevels('codex', remote ?? choice)
    rows.set(choice.id, {
      ...(model ?? {
        id: choice.id,
        model: choice.id,
        supportedReasoningEfforts: levels.map((reasoningEffort) => ({
          reasoningEffort,
          description: '',
        })),
        defaultReasoningEffort: levels.includes('medium') ? 'medium' : (levels[0] ?? 'medium'),
        isDefault: false,
      }),
      displayName: choice.name ?? model?.displayName ?? remote?.name ?? choice.id,
      description: ('description' in choice && choice.description) || model?.description || '',
      hidden: false,
    })
  }
  for (const model of own) {
    if (!rows.has(model.id))
      rows.set(model.id, gateway.complete ? { ...model, hidden: true } : model)
  }
  return [...rows.values()]
}
