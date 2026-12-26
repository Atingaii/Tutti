import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { scanDiscoveredProvidersWithSecrets } from './adapters'
import { gatewayReader } from './gateway'

describe('gateway model requests', () => {
  let dir: string
  beforeEach(async () => {
    dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-gateway-'))
  })
  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  const address = 'http://127.0.0.1:4321/gateway'

  it('uses the selected profile and preserves manually ordered Codex catalog labels', async () => {
    const requests: { url: string; headers: Headers; redirect?: string }[] = []
    const agent = {
      agentId: 'codex',
      harnessId: 'codex',
      env: { WORK_KEY: 'work', OPENAI_API_KEY: 'unrelated', CODEX_HOME: '/unused' },
      configDir: dir,
      platform: 'linux',
    } as const
    const read = gatewayReader({
      ...agent,
      fetch: async (input, init) => {
        requests.push({
          url: String(input),
          headers: new Headers(init?.headers),
          redirect: init?.redirect,
        })
        return Response.json({ data: [{ id: 'extra' }] })
      },
    })
    await writeFile(
      path.join(dir, 'config.toml'),
      [
        'model_provider = "other"',
        'profile = "chosen"',
        '[profiles.chosen]',
        'model_provider = "work"',
        'model = "pinned"',
        'model_catalog_json = "catalog.json"',
        '[model_providers.other]',
        'base_url = "http://127.0.0.1:1111"',
        'experimental_bearer_token = "other"',
        '[model_providers.work]',
        'base_url = "http://127.0.0.1:4321/gateway"',
        'env_key = "WORK_KEY"',
        'http_headers = { X-Team = "test" }',
      ].join('\n'),
    )
    await writeFile(
      path.join(dir, 'catalog.json'),
      JSON.stringify({
        models: [
          { slug: 'custom', display_name: 'My model', visibility: 'list' },
          { slug: 'private', visibility: 'hide' },
        ],
      }),
    )
    const scanned = await scanDiscoveredProvidersWithSecrets({
      ...agent,
      presets: [],
      existingProviders: [],
    })
    expect(scanned.map(({ discovered }) => [discovered.configKey, discovered.model])).toEqual([
      ['other', null],
      ['work', 'pinned'],
    ])
    expect(await read('other')).toBeNull()
    const list = await read('work')
    expect(list?.configured).toEqual([{ id: 'custom', name: 'My model' }, { id: 'pinned' }])
    expect(list?.discovered.map((model) => model.id)).toEqual(['extra'])
    expect(requests).toHaveLength(1)
    expect(requests[0]?.url).toBe(address + '/v1/models')
    expect(requests[0]?.redirect).toBe('error')
    expect(requests[0]?.headers.get('authorization')).toBe('Bearer work')
    expect(requests[0]?.headers.get('x-team')).toBe('test')
    expect(JSON.stringify(list)).not.toContain('Bearer')
  })

  it('keeps the previous gateway list on partial or empty reads and forgets it on key changes', async () => {
    let checked = 0
    let response: () => Response = () => Response.json({ data: [{ id: 'original' }] })
    const read = gatewayReader({
      agentId: 'claude-code',
      harnessId: 'claude-code',
      platform: 'linux',
      configDir: dir,
      env: {},
      now: () => checked,
      fetch: async () => response(),
    })
    const configure = (token: string) =>
      writeFile(
        path.join(dir, 'settings.json'),
        JSON.stringify({
          modelPicker: { options: [{ model: 'local', label: 'Local' }] },
          env: { ANTHROPIC_BASE_URL: address, ANTHROPIC_AUTH_TOKEN: token },
        }),
      )
    const ids = async () => {
      checked += 60_000
      const list = await read(address)
      expect(list?.configured).toEqual([{ id: 'local', name: 'Local' }])
      return list?.discovered.map((model) => model.id)
    }
    await configure('test-a')
    expect(await ids()).toEqual(['original'])
    response = () => Response.json({ data: [{ id: 'extra' }], has_more: true })
    expect(await ids()).toEqual(['original', 'extra'])
    response = () => Response.json({ data: [] })
    expect(await ids()).toEqual(['original', 'extra'])
    response = () => {
      throw new DOMException('timeout', 'TimeoutError')
    }
    expect(await ids()).toEqual(['original', 'extra'])
    await configure('test-b')
    expect(await ids()).toEqual([])
  })

  it('never uses a Codex sign-in for discovery or probes a managed provider', async () => {
    const sent: string[] = []
    const read = gatewayReader({
      agentId: 'codex',
      harnessId: 'codex',
      platform: 'linux',
      configDir: dir,
      env: { OPENAI_API_KEY: 'unrelated' },
      fetch: async (input) => {
        sent.push(String(input))
        return Response.json({ data: [] })
      },
    })
    for (const [id, auth] of [
      ['custom', true],
      ['kettu_test', false],
      ['openai', false],
    ] as const) {
      const config = [
        'model_provider = "' + id + '"',
        '[model_providers.' + id + ']',
        'base_url = "http://127.0.0.1:4321/gateway"',
        'requires_openai_auth = ' + auth,
      ]
      await writeFile(path.join(dir, 'config.toml'), config.join('\n'))
      expect(await read(id)).toBeNull()
    }
    expect(sent).toEqual([])
  })

  it('keeps Claude credentials beside their address, even when a local file overrides it', async () => {
    const sent: { url: string; headers: Headers }[] = []
    const read = gatewayReader({
      agentId: 'claude-code',
      harnessId: 'claude-code',
      platform: 'linux',
      configDir: dir,
      env: { ANTHROPIC_API_KEY: 'unrelated', ANTHROPIC_CUSTOM_HEADERS: 'X-Other: unrelated' },
      fetch: async (input, init) => {
        sent.push({ url: String(input), headers: new Headers(init?.headers) })
        return Response.json({ data: [{ id: 'first' }], has_more: true })
      },
    })
    const save = (name: string, env: Record<string, string>) =>
      writeFile(path.join(dir, name), JSON.stringify({ env }))
    await save('settings.json', { ANTHROPIC_BASE_URL: address, ANTHROPIC_AUTH_TOKEN: 'configured' })
    const other = 'http://127.0.0.1:1111'
    await save('settings.local.json', { ANTHROPIC_BASE_URL: other })
    expect(await read(other)).toBeNull()
    expect(await read(address)).toBeNull()
    await save('settings.local.json', {
      ANTHROPIC_BASE_URL: address,
      ANTHROPIC_AUTH_TOKEN: 'local',
    })
    const list = await read(address)
    expect(list?.complete).toBe(false)
    expect(list?.discovered.map((m) => m.id)).toEqual(['first'])
    expect(sent).toHaveLength(1)
    expect(sent[0]?.headers.get('authorization')).toBe('Bearer local')
    expect(sent[0]?.headers.get('x-api-key')).toBeNull()
    expect(sent[0]?.headers.get('x-other')).toBeNull()
    await save('settings.local.json', { CLAUDE_CODE_USE_BEDROCK: '1' })
    expect(await read(address)).toBeNull()
    expect(sent).toHaveLength(1)
  })
})
