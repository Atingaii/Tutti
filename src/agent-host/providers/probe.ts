// Connectivity testing and `/v1/models` synchronization for model providers and local gateways.

import {
  PROVIDER_PROTOCOLS,
  isLocalEndpoints,
  isOpenAIResponsesEndpoint,
  isModelReasoningLevel,
  isProviderProtocol,
  splitGeminiEndpoint,
  type ModelReasoningLevel,
  type ProviderAuthKind,
  type ProviderDiscoveredModel,
  type ProviderEndpoints,
  type ProviderProbeMode,
  type ProviderProtocol,
  type ProviderTestResult,
} from '@shared/providers'
import { createRedactor } from '@shared/log/redact'
import type { Fetch } from '../proxy-fetch'
import { readLimited } from '../registry'

const PROBE_TIMEOUT_MS = 15_000
const MAX_MODELS_RESPONSE_BYTES = 2 * 1024 * 1024
const MAX_ERROR_BODY_BYTES = 4 * 1024
const ANTHROPIC_VERSION = '2023-06-01'

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function stripTrailingSlash(url: string): string {
  return url.replace(/\/+$/, '')
}

/** Builds the `/models` URL from a protocol base URL. */
export function modelsEndpointUrl(baseUrl: string, protocol: ProviderProtocol): string {
  const base = stripTrailingSlash(baseUrl)
  if (protocol === 'gemini') {
    const { base: root, version } = splitGeminiEndpoint(base)
    return `${root}/${version}/models?pageSize=1000`
  }
  if (protocol === 'anthropic') {
    return base.endsWith('/v1') ? `${base}/models` : `${base}/v1/models`
  }
  if (/\/v\d+(?:beta\d*)?(?:\/openai)?$/i.test(base)) return `${base}/models`
  return `${base}/v1/models`
}

/** Builds the inference endpoint URL for a protocol probe; Gemini names the model in its path. */
export function inferenceEndpointUrl(
  baseUrl: string,
  protocol: ProviderProtocol,
  model = 'test',
): string {
  const base = stripTrailingSlash(baseUrl)
  switch (protocol) {
    case 'gemini': {
      const { base: root, version } = splitGeminiEndpoint(base)
      return `${root}/${version}/models/${encodeURIComponent(model)}:generateContent`
    }
    case 'anthropic':
      return base.endsWith('/v1') ? `${base}/messages` : `${base}/v1/messages`
    case 'chat':
      return `${base}/chat/completions`
    case 'responses':
      return `${base}/responses`
  }
}

export function buildProviderAuthHeaders(
  protocol: ProviderProtocol,
  authKind: ProviderAuthKind,
  apiKey: string | null,
  extraHeaders?: Record<string, string>,
): Record<string, string> {
  const headers: Record<string, string> = { ...(extraHeaders ?? {}) }
  if (protocol === 'anthropic' && !hasHeader(headers, 'anthropic-version')) {
    headers['anthropic-version'] = ANTHROPIC_VERSION
  }
  if (!apiKey || authKind === 'none') return headers
  if (protocol === 'gemini') return { ...headers, 'x-goog-api-key': apiKey }
  if (authKind === 'x-api-key') {
    headers['x-api-key'] = apiKey
  } else {
    headers['Authorization'] = `Bearer ${apiKey}`
  }
  return headers
}

function hasHeader(headers: Record<string, string>, target: string): boolean {
  const lower = target.toLowerCase()
  return Object.keys(headers).some((key) => key.toLowerCase() === lower)
}

function sanitizeErrorText(text: string, apiKey: string | null): string {
  const redact = createRedactor({
    secrets: () => (apiKey ? [apiKey] : []),
  })
  return redact(text).slice(0, 500)
}

function parsePositiveInt(value: unknown): number | null {
  if (typeof value === 'number' && Number.isSafeInteger(value) && value > 0) return value
  return null
}

function extractDiscoveredModels(body: unknown): ProviderDiscoveredModel[] {
  let list: unknown[] = []
  if (Array.isArray(body)) {
    list = body
  } else if (isRecord(body)) {
    if (Array.isArray(body.data)) list = body.data
    else if (Array.isArray(body.models)) list = body.models
  }
  const seen = new Set<string>()
  const out: ProviderDiscoveredModel[] = []
  for (const item of list) {
    if (!isRecord(item)) continue
    // Gemini lists `models/<id>` names, including models that cannot generate content; Google's
    // OpenAI-compatible listing uses the same prefix on its ids.
    const geminiListing =
      typeof item.id !== 'string' &&
      typeof item.name === 'string' &&
      item.name.startsWith('models/')
    const rawId = geminiListing ? (item.name as string) : item.id
    if (typeof rawId !== 'string') continue
    if (
      geminiListing &&
      Array.isArray(item.supportedGenerationMethods) &&
      !item.supportedGenerationMethods.includes('generateContent')
    ) {
      continue
    }
    const id = rawId.trim().replace(/^models\//, '')
    if (id.length === 0 || id.length > 256 || /\s|\0/.test(id) || seen.has(id)) continue
    seen.add(id)
    const contextWindow =
      parsePositiveInt(item.context_window) ??
      parsePositiveInt(item.contextWindow) ??
      parsePositiveInt(item.context_length) ??
      parsePositiveInt(item.max_context_length) ??
      parsePositiveInt(item.max_input_tokens) ??
      parsePositiveInt(item.inputTokenLimit) ??
      null
    const maxOutputTokens =
      parsePositiveInt(item.max_output_tokens) ??
      parsePositiveInt(item.maxOutputTokens) ??
      parsePositiveInt(item.max_completion_tokens) ??
      parsePositiveInt(item.outputTokenLimit)
    const displayName =
      typeof item.display_name === 'string'
        ? item.display_name
        : typeof item.displayName === 'string'
          ? item.displayName
          : ''
    const name =
      displayName.trim().length > 0
        ? displayName.trim()
        : !geminiListing &&
            typeof item.name === 'string' &&
            item.name.trim().length > 0 &&
            item.name.trim() !== id
          ? item.name.trim()
          : undefined
    const reasoning =
      typeof item.reasoning === 'boolean'
        ? item.reasoning
        : typeof item.supports_reasoning === 'boolean'
          ? item.supports_reasoning
          : typeof item.thinking === 'boolean'
            ? item.thinking
            : undefined
    let reasoningLevels: ModelReasoningLevel[] | undefined
    if (
      Array.isArray(item.reasoning_levels) &&
      item.reasoning_levels.every(isModelReasoningLevel)
    ) {
      reasoningLevels = [...new Set(item.reasoning_levels)]
    }
    let protocols: ProviderProtocol[] | undefined
    if (Array.isArray(item.protocols) && item.protocols.every(isProviderProtocol)) {
      const unique = [...new Set(item.protocols)]
      if (unique.length > 0) protocols = unique
    }
    out.push({
      id,
      ...(name ? { name } : {}),
      contextWindow,
      ...(maxOutputTokens !== null ? { maxOutputTokens } : {}),
      ...(reasoning !== undefined ? { reasoning } : {}),
      ...(reasoningLevels ? { reasoningLevels } : {}),
      ...(protocols ? { protocols } : {}),
    })
  }
  return out
}

/** Picks the preferred protocol endpoint to probe `/v1/models` against. */
function pickProbeTarget(
  endpoints: ProviderEndpoints,
): { protocol: ProviderProtocol; baseUrl: string } | null {
  if (endpoints.gemini?.trim()) return { protocol: 'gemini', baseUrl: endpoints.gemini.trim() }
  if (endpoints.responses && isOpenAIResponsesEndpoint(endpoints.responses)) {
    return { protocol: 'responses', baseUrl: endpoints.responses }
  }
  for (const protocol of ['chat', 'responses', 'anthropic'] as const) {
    const url = endpoints[protocol]?.trim()
    if (url) return { protocol, baseUrl: url }
  }
  return null
}

export function chatTokenLimitKey(model: string): 'max_completion_tokens' | 'max_tokens' {
  return /^(?:gpt-(?:[5-9]|\d{2,})|o[1-9])(?:[.-]|$)/i.test(model)
    ? 'max_completion_tokens'
    : 'max_tokens'
}

export interface ProbeProviderOptions {
  endpoints: ProviderEndpoints
  authKind: ProviderAuthKind
  headers?: Record<string, string>
  apiKey: string | null
  modelId?: string
  probeMode?: ProviderProbeMode
  timeoutMs?: number
  fetch?: Fetch
}

async function runMinimalProbe(
  target: { protocol: ProviderProtocol; baseUrl: string },
  options: ProbeProviderOptions,
  isLocal: boolean,
  started: number,
  signal: AbortSignal,
): Promise<ProviderTestResult> {
  const url = inferenceEndpointUrl(target.baseUrl, target.protocol, options.modelId)
  const headers: Record<string, string> = {
    ...buildProviderAuthHeaders(target.protocol, options.authKind, options.apiKey, options.headers),
    'content-type': 'application/json',
  }
  const model = options.modelId || 'test'
  const payload =
    target.protocol === 'gemini'
      ? {
          contents: [{ role: 'user', parts: [{ text: 'hi' }] }],
          generationConfig: { maxOutputTokens: 1 },
        }
      : target.protocol === 'anthropic'
        ? { model, max_tokens: 1, messages: [{ role: 'user', content: 'hi' }] }
        : target.protocol === 'responses'
          ? { model, input: 'hi', max_output_tokens: 16, store: false }
          : { model, [chatTokenLimitKey(model)]: 1, messages: [{ role: 'user', content: 'hi' }] }

  try {
    const response = await (options.fetch ?? fetch)(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(payload),
      redirect: 'error',
      signal,
    })
    const latencyMs = Date.now() - started
    const bodyText = (await readLimited(response, MAX_ERROR_BODY_BYTES)) ?? ''
    if (response.status === 401 || response.status === 403) {
      return {
        outcome: 'auth_error',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: sanitizeErrorText(bodyText || `HTTP ${response.status}`, options.apiKey),
      }
    }
    if (response.ok) {
      return {
        outcome: 'ok',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: null,
      }
    }
    return {
      outcome: 'error',
      isLocal,
      latencyMs,
      models: [],
      httpStatus: response.status,
      message: sanitizeErrorText(bodyText || `HTTP ${response.status}`, options.apiKey),
    }
  } catch (error) {
    return {
      outcome: 'unreachable',
      isLocal,
      latencyMs: Date.now() - started,
      models: [],
      httpStatus: null,
      message: isLocal
        ? 'Local gateway is not running or could not be reached.'
        : sanitizeErrorText((error as Error).message, options.apiKey),
    }
  }
}

export async function testProviderConnection(
  options: ProbeProviderOptions,
): Promise<ProviderTestResult> {
  const isLocal = isLocalEndpoints(options.endpoints)
  const target = pickProbeTarget(options.endpoints)
  if (!target) {
    return {
      outcome: 'error',
      isLocal,
      latencyMs: null,
      models: [],
      httpStatus: null,
      message: 'No protocol endpoint is configured.',
    }
  }
  const started = Date.now()
  const signal = AbortSignal.timeout(options.timeoutMs ?? PROBE_TIMEOUT_MS)
  const minimal = options.probeMode === 'minimal_request'
  const probe = minimal ? runMinimalProbe : probeListing
  const endpoint = (base: string, protocol: ProviderProtocol) =>
    minimal
      ? inferenceEndpointUrl(base, protocol, options.modelId)
      : modelsEndpointUrl(base, protocol)
  const first = await probe(target, options, isLocal, started, signal)
  if (first.httpStatus !== 403) return first
  // A gateway may authorize just one protocol. Never escalate a listing to paid inference.
  const origin = new URL(target.baseUrl).origin
  const tried = new Set([endpoint(target.baseUrl, target.protocol)])
  for (const protocol of PROVIDER_PROTOCOLS) {
    const baseUrl = options.endpoints[protocol]?.trim()
    if (!baseUrl || URL.parse(baseUrl)?.origin !== origin || signal.aborted) continue
    const url = endpoint(baseUrl, protocol)
    if (tried.has(url)) continue
    tried.add(url)
    const next = await probe({ protocol, baseUrl }, options, isLocal, started, signal)
    if (next.outcome === 'ok' || next.httpStatus === 401 || next.httpStatus === 429) return next
    if (minimal && next.httpStatus !== 403) return next
  }
  return {
    ...first,
    outcome: 'error',
    message: first.message || 'Protocol access denied (HTTP 403)',
  }
}

async function probeListing(
  target: { protocol: ProviderProtocol; baseUrl: string },
  options: ProbeProviderOptions,
  isLocal: boolean,
  started: number,
  signal: AbortSignal,
): Promise<ProviderTestResult> {
  const url = modelsEndpointUrl(target.baseUrl, target.protocol)
  const headers = buildProviderAuthHeaders(
    target.protocol,
    isLocal && !options.apiKey ? 'none' : options.authKind,
    options.apiKey,
    options.headers,
  )

  try {
    const response = await (options.fetch ?? fetch)(url, {
      method: 'GET',
      headers,
      redirect: 'error',
      signal,
    })
    const latencyMs = Date.now() - started
    if (response.status === 401 || response.status === 403) {
      const bodyText = (await readLimited(response, MAX_ERROR_BODY_BYTES)) ?? ''
      return {
        outcome: 'auth_error',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: sanitizeErrorText(bodyText || `HTTP ${response.status}`, options.apiKey),
      }
    }
    if (response.status === 404 || response.status === 405 || response.status === 501) {
      void response.body?.cancel()
      return {
        outcome: 'no_models_endpoint',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: 'Endpoint does not expose /v1/models.',
      }
    }
    if (!response.ok) {
      const bodyText = (await readLimited(response, MAX_ERROR_BODY_BYTES)) ?? ''
      return {
        outcome: 'error',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: sanitizeErrorText(bodyText || `HTTP ${response.status}`, options.apiKey),
      }
    }
    const text = await readLimited(response, MAX_MODELS_RESPONSE_BYTES)
    if (text === null) {
      return {
        outcome: 'error',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: 'Model listing response was too large.',
      }
    }
    let parsed: unknown
    try {
      parsed = JSON.parse(text)
    } catch {
      return {
        outcome: 'no_models_endpoint',
        isLocal,
        latencyMs,
        models: [],
        httpStatus: response.status,
        message: 'Model listing endpoint did not return JSON.',
      }
    }
    const models = extractDiscoveredModels(parsed)
    return {
      outcome: 'ok',
      isLocal,
      latencyMs,
      models,
      httpStatus: response.status,
      message: null,
    }
  } catch (error) {
    return {
      outcome: 'unreachable',
      isLocal,
      latencyMs: Date.now() - started,
      models: [],
      httpStatus: null,
      message: isLocal
        ? 'Local gateway is not running or could not be reached.'
        : sanitizeErrorText((error as Error).message, options.apiKey),
    }
  }
}
