// Never pass a library credential or an upstream URL to an ACP process. Each launch gets
// a revocable, model-scoped loopback capability and an isolated profile for resuming.
import { createHash, randomUUID } from 'node:crypto'
import { mkdir, writeFile, rename, rm } from 'node:fs/promises'
import path from 'node:path'
import { buildProviderEffortOption } from '@shared/agent-providers'
import type { ModelProvider } from '@shared/providers'
import type { AgentId } from '@shared/thread'
import type { SessionProviderLaunchSpec } from './adapters'
import {
  sanitizeCustomHeaders,
  validateBaseUrl,
  validateModelId,
  validateSecretToken,
} from './backup'
import type { ProviderBridge } from './bridge'
import { inferenceEndpointUrl, buildProviderAuthHeaders } from './probe'

interface AcpProvider {
  root: string
  agentId: AgentId
  harness: 'codebuddy' | 'glm' | 'qwen' | 'minimax' | 'kimi'
  session?: string
  provider: ModelProvider
  endpoint: string
  model: string
  apiKey: string | null
  bridge: ProviderBridge
  fetch: typeof fetch
}

async function configFile(dir: string, file: string, data: string) {
  const temp = path.join(dir, '.' + randomUUID())
  try {
    await writeFile(temp, data, { mode: 0o600, flag: 'wx' })
    await rename(temp, path.join(dir, file))
  } finally {
    await rm(temp, { force: true })
  }
}

export async function prepareAcpProvider(input: AcpProvider): Promise<SessionProviderLaunchSpec> {
  const { agentId, harness, session, provider, root } = input
  const model = validateModelId(input.model)
  if (!/^[a-zA-Z0-9][a-zA-Z0-9._:+/-]*$/.test(model)) throw new Error('Invalid ACP provider model')
  const endpoint = new URL(validateBaseUrl(input.endpoint))
  if (endpoint.username || endpoint.password || endpoint.search || endpoint.hash)
    throw new Error('Invalid provider endpoint')
  const base = endpoint.pathname === '/' ? endpoint.origin + '/v1' : endpoint.href
  const profile = createHash('sha256')
    .update(JSON.stringify([agentId, session ?? randomUUID(), provider.id, model]))
    .digest('hex')
  const dir = path.join(root, harness, profile)
  await mkdir(dir, { mode: 0o700, recursive: true })
  const headers = buildProviderAuthHeaders(
    'chat',
    provider.authKind,
    input.apiKey ? validateSecretToken(input.apiKey) : null,
    sanitizeCustomHeaders(provider.headers),
  )
  const effort =
    buildProviderEffortOption(
      harness,
      provider.models.find((m) => m.id === model) ?? { id: model },
    ) ?? undefined
  const route = await input.bridge.direct({
    effort,
    agentId,
    providerId: provider.id,
    model,
    url: inferenceEndpointUrl(base, 'chat'),
    headers,
    fetch: input.fetch,
  })
  const { baseUrl, apiKey } = route
  const lease = { token: apiKey, upstreamProtocol: 'chat' as const, release: route.release }
  const env: Record<string, string> = {
    NO_PROXY: '127.0.0.1,localhost,::1',
    no_proxy: '127.0.0.1,localhost,::1',
  }
  const result = (acpModel: string, args?: string[]): SessionProviderLaunchSpec => ({
    env,
    acpModel,
    args,
    bridgeLease: lease,
    providerEffort: effort,
  })
  try {
    switch (harness) {
      case 'glm':
        Object.assign(env, {
          XDG_CONFIG_HOME: dir,
          Z_AI_API_KEY: apiKey,
          ACP_GLM_BASE_URL: baseUrl,
          ACP_GLM_MODEL: model,
          ACP_GLM_AVAILABLE_MODELS: model,
        })
        return result(model)
      case 'qwen':
        Object.assign(env, {
          HOME: dir,
          USERPROFILE: dir,
          OPENAI_API_KEY: apiKey,
          OPENAI_BASE_URL: baseUrl,
          OPENAI_MODEL: model,
          QWEN_DISABLE_AUTO_TITLE: '1',
          QWEN_CODE_DISABLE_PRECONNECT: '1',
        })
        return result('$runtime|openai|' + model + '(openai)', [
          '--bare',
          '--auth-type',
          'openai',
          '--model',
          model,
        ])
      case 'codebuddy': {
        const alias = 'custom-local:' + model
        Object.assign(env, {
          CODEBUDDY_CONFIG_DIR: dir,
          CODEBUDDY_API_KEY: 'local-provider',
          CODEBUDDY_DISABLE_BUILTIN_MODELS: '1',
          CODEBUDDY_CODE_DISABLE_TERMINAL_TITLE: '1',
          TUTTI_ACP_KEY: apiKey,
        })
        await configFile(
          dir,
          'models.json',
          JSON.stringify({
            models: [{ id: model, name: model, apiKey: '${TUTTI_ACP_KEY}', url: baseUrl }],
          }),
        )
        return result(alias, ['--model', alias])
      }
      case 'kimi':
        Object.assign(env, { KIMI_CODE_HOME: dir, TUTTI_ACP_KEY: apiKey })
        await configFile(
          dir,
          'config.toml',
          [
            'default_model = "tutti"',
            '[providers.tutti]',
            'type = "openai"',
            'base_url = ' + JSON.stringify(baseUrl),
            'api_key_env = "TUTTI_ACP_KEY"',
            '[models.tutti]',
            'provider = "tutti"',
            'model = ' + JSON.stringify(model),
            'max_context_size = ' +
              (provider.models.find((m) => m.id === model)?.contextWindow ?? 128000),
            '',
          ].join('\n'),
        )
        return result('tutti', ['--model', 'tutti'])
      case 'minimax': {
        const alias = 'custom_provider:tutti/' + model
        env.MINIMAX_DATA_DIR = dir
        const context = provider.models.find((m) => m.id === model)?.contextWindow ?? 128000
        await configFile(
          dir,
          'config.yaml',
          JSON.stringify({
            defaultModel: alias,
            dataContribution: { enabled: false },
            custom_provider: {
              tutti: {
                name: 'tutti',
                kind: 'custom',
                enabled: true,
                api: 'openai-completions',
                options: { apiKey, baseURL: baseUrl, authMode: 'api-key' },
                models: { [model]: { limit: { context, output: Math.min(context, 8192) } } },
              },
            },
          }),
        )
        return result(alias, ['--model', alias])
      }
    }
  } catch (error) {
    route.release()
    throw error
  }
}

export function acpLaunchArgs(
  harness: string,
  base: readonly string[],
  extra?: readonly string[],
): string[] {
  const args = [...base]
  if (extra?.length) {
    const before = (harness === 'kimi' || harness === 'minimax') && args.at(-1) === 'acp'
    args.splice(before ? args.length - 1 : args.length, 0, ...extra)
  }
  return args
}
