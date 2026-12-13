import { describe, expect, it } from 'vitest'
import type { AgentStatus } from '@shared/agent-host'
import { DEFAULT_SETTINGS } from '@shared/settings'
import { buildAgentHealth, sanitizeDiagnosticText, sanitizeEndpointUrl } from './agent-health'

function makeStatus(overrides: Partial<AgentStatus> = {}): AgentStatus {
  return {
    id: 'claude-code',
    name: 'Claude Code',
    harnessId: 'claude-code',
    harnessName: 'Claude Code',
    isDefault: true,
    hidden: false,
    apiKey: null,
    state: 'available',
    version: '2.1.290',
    package: {
      name: '@anthropic-ai/claude-agent-sdk',
      version: '0.3.314',
      installed: true,
      isSdk: true,
    },
    signIn: 'signed-in',
    authMethods: [],
    canLogout: true,
    account: { kind: 'account', label: 'Claude Max', email: 'alice@example.com' },
    limits: [],
    detail: null,
    installUrl: null,
    progress: [],
    launchCommand: 'claude',
    binaryOverride: null,
    binaryCommand: null,
    update: null,
    updateCheckedAt: null,
    updateSkipped: false,
    task: null,
    installMethods: [],
    cli: {
      command: 'claude',
      installed: {
        path: '/Users/alice/.local/bin/claude',
        version: '2.1.290',
        variable: null,
        problem: null,
      },
      method: 'script',
      update: null,
    },
    configDir: null,
    kettuServer: { runs: true, active: null },
    capabilities: {
      loadSession: true,
      listSessions: true,
      resumeSession: true,
      closeSession: true,
      deleteSession: true,
      forkSession: true,
      forkAtMessage: true,
      steering: true,
      reports: true,
      context: true,
      liveContext: true,
      account: true,
      mcpHttp: true,
      prompt: null,
    },
    ...overrides,
  }
}

describe('diagnostic sanitization', () => {
  it('redacts tokens, API keys, headers, URL credentials, and query secrets', () => {
    const raw =
      'Proxy http://alice:supersecret@127.0.0.1:7890 failed with Bearer eyJhbGciOiJIUzI1NiJ9.abc ' +
      'key sk-ant-api03-secretvalue12345 and https://gw.example.com/v1?api_key=mysecret&x=1 ' +
      'x-api-key: topsecretvalue'
    const clean = sanitizeDiagnosticText(raw)
    expect(clean).not.toContain('supersecret')
    expect(clean).not.toContain('eyJhbGciOiJIUzI1NiJ9')
    expect(clean).not.toContain('sk-ant-api03-secretvalue12345')
    expect(clean).not.toContain('mysecret')
    expect(clean).not.toContain('topsecretvalue')
    expect(clean).toContain('http://127.0.0.1:7890')
    expect(clean).toContain('<redacted>')
  })

  it('sanitizes endpoint URLs by stripping userinfo, query, and hash', () => {
    expect(
      sanitizeEndpointUrl('https://user:pass@proxy.example.com/anthropic/?key=secret#frag'),
    ).toEqual({
      ok: true,
      redacted: 'https://proxy.example.com/anthropic',
      insecure: false,
    })
    expect(sanitizeEndpointUrl('http://remote.example.com/v1')).toEqual({
      ok: true,
      redacted: 'http://remote.example.com/v1',
      insecure: true,
    })
    expect(sanitizeEndpointUrl('http://127.0.0.1:4000/v1')).toEqual({
      ok: true,
      redacted: 'http://127.0.0.1:4000/v1',
      insecure: false,
    })
    expect(sanitizeEndpointUrl('ftp://example.com')).toMatchObject({ ok: false })
  })
})

describe('buildAgentHealth', () => {
  it('reports healthy Claude Code without exposing secrets from env or settings', async () => {
    const health = await buildAgentHealth({
      status: makeStatus(),
      env: {
        ANTHROPIC_API_KEY: 'sk-ant-api03-never-leak-this',
        ANTHROPIC_BASE_URL: 'https://user:pass@gateway.example.com/v1?token=secret123',
        HTTPS_PROXY: 'http://bob:proxypass@proxy.corp.example:8080',
      },
      platform: 'darwin',
      settings: { proxy: DEFAULT_SETTINGS.proxy, agentProxies: {} },
      node: {
        nodePath: '/opt/homebrew/bin/node',
        nodeVersion: '22.19.0',
        npmPath: '/opt/homebrew/bin/npm',
      },
      packageEntry:
        '/Users/alice/.kettu/agents/claude-code/0.3.314/node_modules/@anthropic-ai/claude-agent-sdk/sdk.mjs',
      claudeSettings: { model: 'claude-sonnet-5-5' },
      isFile: async () => true,
      probeProxy: async () => 'skipped',
      now: 1_700_000_000_000,
    })

    expect(health.overall).toBe('ok')
    const serialized = JSON.stringify(health)
    expect(serialized).not.toContain('never-leak-this')
    expect(serialized).not.toContain('proxypass')
    expect(serialized).not.toContain('secret123')
    expect(serialized).not.toContain('user:pass')

    const proxy = health.checks.find((c) => c.id === 'proxy')
    expect(proxy?.level).toBe('ok')
    expect(proxy?.meta?.redactedUrl).toBe('http://proxy.corp.example:8080')

    const endpoint = health.checks.find((c) => c.id === 'endpoint')
    expect(endpoint?.level).toBe('ok')
    expect(endpoint?.meta?.redactedUrl).toBe('https://gateway.example.com/v1')

    const auth = health.checks.find((c) => c.id === 'auth')
    expect(auth?.level).toBe('ok')
    expect(auth?.meta?.envVars).toContain('ANTHROPIC_API_KEY')

    const models = health.checks.find((c) => c.id === 'models')
    expect(models?.meta?.configuredModel).toBe('claude-sonnet-5-5')
  })
})
