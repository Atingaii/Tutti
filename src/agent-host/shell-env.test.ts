// Unit tests for shell-env proxy resolution: global proxy, per-agent follow/direct/custom overrides,
// case-insensitive stripping, Windows single-case writes, and loopback NO_PROXY guarantees (#3108).

import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { describe, expect, it } from 'vitest'
import type { Platform } from '@shared/platform'
import type { AgentProxySettings, ProxySettings } from '@shared/settings'
import type { Env } from './find-command'
import {
  applyAgentProxy,
  applyProxy,
  ensureLoopbackNoProxy,
  EnvironmentService,
  extractNoProxyHost,
  mergeLoopbackNoProxy,
  resolveShellEnvironment,
  stripProxyEnv,
} from './shell-env'

function createEnvService(options: { platform: Platform; baseEnv: Env }): EnvironmentService {
  return new EnvironmentService({
    platform: options.platform,
    nodeRuntime: { command: process.execPath, env: {} },
    baseEnv: options.baseEnv,
    resolve: async ({ baseEnv }) => ({
      env: baseEnv,
      source: 'inherited',
      shell: null,
      durationMs: 0,
      warning: null,
    }),
    probe: async () => ({ nodeVersion: null, npmPath: null, nodePath: null }),
  })
}

describe('stripProxyEnv and loopback NO_PROXY helpers', () => {
  it('strips HTTP_PROXY, HTTPS_PROXY, ALL_PROXY, and NO_PROXY in every letter case', () => {
    const cleaned = stripProxyEnv({
      PATH: '/usr/bin',
      HOME: '/Users/alice',
      HTTP_PROXY: 'http://a:1',
      http_proxy: 'http://a:1',
      HTTPS_PROXY: 'http://b:2',
      https_proxy: 'http://b:2',
      ALL_PROXY: 'socks5://c:3',
      all_proxy: 'socks5://c:3',
      NO_PROXY: '.corp',
      no_proxy: '.corp',
      Http_Proxy: 'http://mixed:4',
      No_Proxy: 'mixed.local',
      CUSTOM_VAR: 'keep',
    })
    expect(cleaned).toEqual({
      PATH: '/usr/bin',
      HOME: '/Users/alice',
      CUSTOM_VAR: 'keep',
    })
  })

  it('merges user NO_PROXY lists with localhost, 127.0.0.1, and ::1 without duplicates', () => {
    expect(mergeLoopbackNoProxy('')).toBe('localhost,127.0.0.1,::1')
    expect(mergeLoopbackNoProxy('.internal; LOCALHOST\n10.0.0.0/8, <LOCAL>')).toBe(
      '.internal,localhost,10.0.0.0/8,<local>,127.0.0.1,::1',
    )
  })

  it('adds loopback NO_PROXY only when an active proxy variable exists', () => {
    const clean = { PATH: '/usr/bin' }
    expect(ensureLoopbackNoProxy(clean, 'darwin')).toBe(clean)

    const withPosix = ensureLoopbackNoProxy(
      { PATH: '/usr/bin', https_proxy: 'http://127.0.0.1:7890', no_proxy: '.corp' },
      'darwin',
    )
    expect(withPosix.NO_PROXY).toBe('.corp,localhost,127.0.0.1,::1')
    expect(withPosix.no_proxy).toBe('.corp,localhost,127.0.0.1,::1')

    const withWin = ensureLoopbackNoProxy(
      { PATH: 'C:\\Windows', https_proxy: 'http://127.0.0.1:7890', no_proxy: '.corp' },
      'win32',
    )
    expect(withWin.NO_PROXY).toBe('.corp,localhost,127.0.0.1,::1')
    expect('no_proxy' in withWin).toBe(false)
  })
})

describe('applyAgentProxy (#3108)', () => {
  const baseWithOsProxy: Env = {
    PATH: '/usr/bin',
    HTTP_PROXY: 'http://os-proxy:8080',
    http_proxy: 'http://os-proxy:8080',
    HTTPS_PROXY: 'http://os-proxy:8080',
    https_proxy: 'http://os-proxy:8080',
    ALL_PROXY: 'socks5://os-proxy:1080',
    all_proxy: 'socks5://os-proxy:1080',
    NO_PROXY: '.os.local',
    no_proxy: '.os.local',
    Http_Proxy: 'http://mixed-os:8080',
  }

  const globalCustom: ProxySettings = {
    mode: 'custom',
    url: 'http://global-proxy:8888',
    noProxy: '.global.local',
  }

  it('follows global environment or custom proxy when override is absent or follow', () => {
    for (const override of [undefined, { mode: 'follow' } as AgentProxySettings]) {
      const envInherited = applyAgentProxy(
        baseWithOsProxy,
        { mode: 'environment' },
        override,
        'darwin',
      )
      expect(envInherited).toEqual(applyProxy(baseWithOsProxy, { mode: 'environment' }, 'darwin'))
      expect(envInherited.HTTPS_PROXY).toBe('http://os-proxy:8080')
      expect(envInherited.NO_PROXY).toBe('.os.local,localhost,127.0.0.1,::1')

      const envGlobalCustom = applyAgentProxy(baseWithOsProxy, globalCustom, override, 'darwin')
      expect(envGlobalCustom).toEqual(applyProxy(baseWithOsProxy, globalCustom, 'darwin'))
      expect(envGlobalCustom.HTTP_PROXY).toBe('http://global-proxy:8888')
      expect(envGlobalCustom.HTTPS_PROXY).toBe('http://global-proxy:8888')
      expect(envGlobalCustom.http_proxy).toBe('http://global-proxy:8888')
      expect(envGlobalCustom.https_proxy).toBe('http://global-proxy:8888')
      expect(envGlobalCustom.ALL_PROXY).toBeUndefined()
      expect(envGlobalCustom.all_proxy).toBeUndefined()
      expect(envGlobalCustom.NO_PROXY).toBe('.global.local,localhost,127.0.0.1,::1')
      expect(envGlobalCustom.no_proxy).toBe('.global.local,localhost,127.0.0.1,::1')
    }
  })

  it('strips all proxy environment variables in direct mode even when global or OS proxy is set', () => {
    for (const globalProxy of [{ mode: 'environment' } as ProxySettings, globalCustom]) {
      for (const platform of ['darwin', 'linux', 'win32'] as const) {
        const direct = applyAgentProxy(baseWithOsProxy, globalProxy, { mode: 'direct' }, platform)
        expect(direct).toEqual({ PATH: '/usr/bin' })
        for (const key of Object.keys(direct)) {
          expect(['HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY']).not.toContain(
            key.toUpperCase(),
          )
        }
      }
    }
  })

  it('applies custom HTTP proxy with both upper/lower keys on POSIX and uppercase-only on Windows', () => {
    const custom: AgentProxySettings = {
      mode: 'custom',
      url: '  http://agent-proxy:7890  ',
      noProxy: '  .cn, .deepseek.com  ',
    }

    const mac = applyAgentProxy(baseWithOsProxy, globalCustom, custom, 'darwin')
    expect(mac).toEqual({
      PATH: '/usr/bin',
      HTTP_PROXY: 'http://agent-proxy:7890',
      http_proxy: 'http://agent-proxy:7890',
      HTTPS_PROXY: 'http://agent-proxy:7890',
      https_proxy: 'http://agent-proxy:7890',
      NO_PROXY: '.cn,.deepseek.com,localhost,127.0.0.1,::1',
      no_proxy: '.cn,.deepseek.com,localhost,127.0.0.1,::1',
    })

    const win = applyAgentProxy(baseWithOsProxy, globalCustom, custom, 'win32')
    expect(win).toEqual({
      PATH: '/usr/bin',
      HTTP_PROXY: 'http://agent-proxy:7890',
      HTTPS_PROXY: 'http://agent-proxy:7890',
      NO_PROXY: '.cn,.deepseek.com,localhost,127.0.0.1,::1',
    })
  })

  it('sets ALL_PROXY (and lowercase on POSIX) for custom SOCKS proxies with loopback NO_PROXY', () => {
    const socks: AgentProxySettings = {
      mode: 'custom',
      url: 'socks5://127.0.0.1:1080',
      noProxy: '',
    }

    const linux = applyAgentProxy(baseWithOsProxy, globalCustom, socks, 'linux')
    expect(linux).toEqual({
      PATH: '/usr/bin',
      HTTP_PROXY: 'socks5://127.0.0.1:1080',
      http_proxy: 'socks5://127.0.0.1:1080',
      HTTPS_PROXY: 'socks5://127.0.0.1:1080',
      https_proxy: 'socks5://127.0.0.1:1080',
      ALL_PROXY: 'socks5://127.0.0.1:1080',
      all_proxy: 'socks5://127.0.0.1:1080',
      NO_PROXY: 'localhost,127.0.0.1,::1',
      no_proxy: 'localhost,127.0.0.1,::1',
    })

    const win = applyAgentProxy(baseWithOsProxy, globalCustom, socks, 'win32')
    expect(win).toEqual({
      PATH: '/usr/bin',
      HTTP_PROXY: 'socks5://127.0.0.1:1080',
      HTTPS_PROXY: 'socks5://127.0.0.1:1080',
      ALL_PROXY: 'socks5://127.0.0.1:1080',
      NO_PROXY: 'localhost,127.0.0.1,::1',
    })
  })
})

describe('proxy variables of the environment, for programs that read one letter case', () => {
  // What proxy apps offer to copy into a shell's startup file.
  const copied: Env = {
    https_proxy: 'http://127.0.0.1:7890',
    http_proxy: 'http://127.0.0.1:7890',
    all_proxy: 'socks5://127.0.0.1:7890',
  }

  it('gives the host and its workers the same environment proxy without mutating the shell', () => {
    const os = { https_proxy: 'http://proxy.invalid:80', HTTP_PROXY: 'https://proxy.invalid:81' }
    const inherited = applyProxy(os, { mode: 'environment' }, 'linux')
    expect(inherited).toMatchObject({ HTTPS_PROXY: os.https_proxy, http_proxy: os.HTTP_PROXY })
    expect(inherited).toEqual(applyAgentProxy(os, { mode: 'environment' }, undefined, 'linux'))
    expect(Object.keys(os)).toEqual(['https_proxy', 'HTTP_PROXY'])
  })

  it('gives an agent lowercase variables in uppercase too', () => {
    const env = applyAgentProxy(copied, { mode: 'environment' }, undefined, 'darwin')
    expect(env).toMatchObject({
      ...copied,
      HTTPS_PROXY: 'http://127.0.0.1:7890',
      HTTP_PROXY: 'http://127.0.0.1:7890',
    })
    // A SOCKS address stays under the names the user gave it: some programs stop at one.
    expect(env.ALL_PROXY).toBeUndefined()
  })

  it('keeps names that are set, empty ones and SOCKS addresses as they are', () => {
    const own = { HTTPS_PROXY: 'http://a:1', https_proxy: 'http://b:2', HTTP_PROXY: '' }
    expect(applyProxy(own, { mode: 'environment' }, 'linux')).toMatchObject(own)
    const socks = applyProxy({ https_proxy: 'socks5://c:3' }, { mode: 'environment' }, 'linux')
    expect(socks.HTTPS_PROXY).toBeUndefined()
  })

  it('adds no second spelling on Windows, whose names have no case', () => {
    const env = applyProxy({ https_proxy: 'http://b:2' }, { mode: 'environment' }, 'win32')
    expect(Object.keys(env).filter((name) => /^https_proxy$/i.test(name))).toEqual(['https_proxy'])
  })
})

describe('EnvironmentService per-agent proxy isolation (#3108)', () => {
  it('passes inherited HTTP proxy names to case-sensitive clients without changing the global environment', async () => {
    const service = createEnvService({
      platform: 'darwin',
      baseEnv: {
        PATH: '/usr/bin',
        HTTP_PROXY: 'http://internal.invalid:8080',
        https_proxy: 'http://internal.invalid:8888',
        no_proxy: '.corp.invalid',
      },
    })
    await service.ready()
    service.setProxy({ mode: 'environment' })
    for (const id of ['cursor', 'codex'] as const) {
      const env = service.agentEnv(id)
      expect(env.HTTPS_PROXY).toBe('http://internal.invalid:8888')
      expect(env.http_proxy).toBe('http://internal.invalid:8080')
      expect(env.NO_PROXY).toBe('.corp.invalid,localhost,127.0.0.1,::1')
    }
    expect(service.agentEnv().HTTPS_PROXY).toBeUndefined()
    expect(service.agentEnv().http_proxy).toBeUndefined()
    service.setAgentProxies({ cursor: { mode: 'direct' } })
    expect(service.agentEnv('cursor').HTTPS_PROXY).toBeUndefined()
    expect(service.agentEnv('cursor').https_proxy).toBeUndefined()
  })

  it('keeps explicit, conflicting, empty and SOCKS values as supplied', () => {
    const env = {
      http_proxy: 'http://lower.invalid',
      HTTP_PROXY: '',
      https_proxy: 'socks5://proxy.invalid',
      ALL_PROXY: 'http://all.invalid',
    }
    const inherited = applyAgentProxy(env, { mode: 'environment' }, undefined, 'linux')
    expect(inherited).toMatchObject(env)
    expect(inherited.HTTPS_PROXY).toBeUndefined()
    expect(inherited.all_proxy).toBeUndefined()
    const upper = applyAgentProxy(
      { HTTPS_PROXY: 'http://proxy.invalid' },
      { mode: 'environment' },
      undefined,
      'win32',
    )
    expect(upper.https_proxy).toBeUndefined()
  })

  it('isolates per-agent proxy overrides from global agentEnv() and other agents', async () => {
    const service = createEnvService({
      platform: 'darwin',
      baseEnv: {
        PATH: '/usr/bin',
        HTTP_PROXY: 'http://shell-proxy:8080',
        https_proxy: 'http://shell-proxy:8080',
      },
    })
    await service.ready()
    service.setProxy({
      mode: 'custom',
      url: 'http://global-proxy:7890',
      noProxy: '.corp.local',
    })
    service.setConfigFolders({
      'claude-code': { variable: 'CLAUDE_CONFIG_DIR', path: '/tmp/claude-default' },
      'claude-code~work': { variable: 'CLAUDE_CONFIG_DIR', path: '/tmp/claude-work' },
    })
    service.setAgentProxies({
      deepseek: { mode: 'direct' },
      'claude-code~work': {
        mode: 'custom',
        url: 'socks5://127.0.0.1:10808',
        noProxy: '.work.internal',
      },
    })

    // Global agentEnv() (used by git, npx, harness installs/updates, Tutti) stays on global proxy.
    const globalEnv = service.agentEnv()
    expect(globalEnv.HTTPS_PROXY).toBe('http://global-proxy:7890')
    expect(globalEnv.ALL_PROXY).toBeUndefined()
    expect(globalEnv.NO_PROXY).toBe('.corp.local,localhost,127.0.0.1,::1')
    expect(globalEnv.CLAUDE_CONFIG_DIR).toBeUndefined()

    // Agent without override follows global proxy and gets its own config folder.
    const defaultClaude = service.agentEnv('claude-code')
    expect(defaultClaude.HTTPS_PROXY).toBe('http://global-proxy:7890')
    expect(defaultClaude.https_proxy).toBe('http://global-proxy:7890')
    expect(defaultClaude.NO_PROXY).toBe('.corp.local,localhost,127.0.0.1,::1')
    expect(defaultClaude.CLAUDE_CONFIG_DIR).toBe('/tmp/claude-default')

    // Direct agent has all proxy variables removed even though both shell and global have proxies.
    const directDeepSeek = service.agentEnv('deepseek')
    expect(directDeepSeek.HTTP_PROXY).toBeUndefined()
    expect(directDeepSeek.http_proxy).toBeUndefined()
    expect(directDeepSeek.HTTPS_PROXY).toBeUndefined()
    expect(directDeepSeek.https_proxy).toBeUndefined()
    expect(directDeepSeek.ALL_PROXY).toBeUndefined()
    expect(directDeepSeek.NO_PROXY).toBeUndefined()
    expect(directDeepSeek.PATH).toBe('/usr/bin')

    // Added instance uses its own SOCKS5 proxy + its own config folder without touching default claude-code.
    const workClaude = service.agentEnv('claude-code~work')
    expect(workClaude.HTTP_PROXY).toBe('socks5://127.0.0.1:10808')
    expect(workClaude.HTTPS_PROXY).toBe('socks5://127.0.0.1:10808')
    expect(workClaude.ALL_PROXY).toBe('socks5://127.0.0.1:10808')
    expect(workClaude.all_proxy).toBe('socks5://127.0.0.1:10808')
    expect(workClaude.NO_PROXY).toBe('.work.internal,localhost,127.0.0.1,::1')
    expect(workClaude.CLAUDE_CONFIG_DIR).toBe('/tmp/claude-work')

    // Updating overrides live switches deepseek back to following global immediately.
    service.setAgentProxies({
      'claude-code~work': { mode: 'direct' },
    })
    expect(service.agentEnv('deepseek').HTTPS_PROXY).toBe('http://global-proxy:7890')
    expect(service.agentEnv('claude-code~work').HTTPS_PROXY).toBeUndefined()
    expect(service.agentEnv('claude-code~work').CLAUDE_CONFIG_DIR).toBe('/tmp/claude-work')
  })
})

describe('proxy off mode and automatic ownRelay NO_PROXY bypass (#5159)', () => {
  it('extracts normalized hostnames and IPs for NO_PROXY from relay URLs', () => {
    expect(extractNoProxyHost('https://relay.example.com:8443/v1')).toBe('relay.example.com')
    expect(extractNoProxyHost('https://RELAY.EXAMPLE.COM./')).toBe('relay.example.com')
    expect(extractNoProxyHost('https://10.20.30.40:4443')).toBe('10.20.30.40')
    expect(extractNoProxyHost('https://[FD00::1]:8443')).toBe('fd00::1')
    expect(extractNoProxyHost('')).toBeNull()
    expect(extractNoProxyHost('not-a-url')).toBeNull()
    expect(extractNoProxyHost(null)).toBeNull()
  })

  it('strips all proxy variables when global proxy mode is off', () => {
    const base: Env = {
      PATH: '/usr/bin',
      HTTP_PROXY: 'http://127.0.0.1:7897',
      https_proxy: 'http://127.0.0.1:7897',
      ALL_PROXY: 'socks5://127.0.0.1:7897',
      NO_PROXY: '.corp.local',
    }
    expect(
      applyProxy(base, { mode: 'off' }, 'linux', { ownRelayUrl: 'https://relay.internal:4443' }),
    ).toEqual({ PATH: '/usr/bin' })
    expect(
      applyAgentProxy(base, { mode: 'off' }, { mode: 'follow' }, 'linux', {
        ownRelayUrl: 'https://relay.internal:4443',
      }),
    ).toEqual({ PATH: '/usr/bin' })
  })

  it('merges ownRelay host into NO_PROXY without duplicating or clobbering user entries', () => {
    const custom: ProxySettings = {
      mode: 'custom',
      url: 'http://127.0.0.1:7897',
      noProxy: '.corp.local, 10.0.0.0/8',
    }
    const linux = applyProxy({ PATH: '/usr/bin' }, custom, 'linux', {
      ownRelayUrl: 'https://relay.selfhosted.io:4443',
    })
    expect(linux.NO_PROXY).toBe(
      '.corp.local,10.0.0.0/8,localhost,127.0.0.1,::1,relay.selfhosted.io',
    )
    expect(linux.no_proxy).toBe(linux.NO_PROXY)

    // Already present (different case): no duplicate added, user casing preserved.
    const deduped = applyProxy(
      { PATH: '/usr/bin' },
      { mode: 'custom', url: 'http://127.0.0.1:7897', noProxy: 'Relay.SelfHosted.IO,.corp.local' },
      'linux',
      { ownRelayUrl: 'https://relay.selfhosted.io:4443' },
    )
    expect(deduped.NO_PROXY).toBe('Relay.SelfHosted.IO,.corp.local,localhost,127.0.0.1,::1')

    // Environment mode with active proxy also merges IPv6 ownRelay host (uppercase-only on Windows).
    const win = applyProxy(
      { PATH: 'C:\\Windows', HTTPS_PROXY: 'http://proxy.corp:8080', no_proxy: '.internal' },
      { mode: 'environment' },
      'win32',
      { ownRelayUrl: 'https://[fd00::42]:4443' },
    )
    expect(win.NO_PROXY).toBe('.internal,localhost,127.0.0.1,::1,fd00::42')
    expect('no_proxy' in win).toBe(false)

    // No active proxy in environment mode: leaves env untouched.
    const clean: Env = { PATH: '/usr/bin' }
    expect(
      applyProxy(clean, { mode: 'environment' }, 'linux', {
        ownRelayUrl: 'https://relay.selfhosted.io:4443',
      }),
    ).toBe(clean)
  })

  it('propagates ownRelayUrl through EnvironmentService to global and per-agent environments', async () => {
    const service = createEnvService({
      platform: 'linux',
      baseEnv: { PATH: '/usr/bin' },
    })
    await service.ready()
    service.setProxy({
      mode: 'custom',
      url: 'http://127.0.0.1:7897',
      noProxy: '.corp.local',
    })
    service.setOwnRelayUrl('https://10.20.30.40:4443')
    service.setAgentProxies({
      deepseek: { mode: 'direct' },
      'claude-code': { mode: 'custom', url: 'http://127.0.0.1:9000', noProxy: '.ai.local' },
    })

    expect(service.agentEnv().NO_PROXY).toBe('.corp.local,localhost,127.0.0.1,::1,10.20.30.40')
    expect(service.agentEnv('claude-code').NO_PROXY).toBe(
      '.ai.local,localhost,127.0.0.1,::1,10.20.30.40',
    )
    expect(service.agentEnv('deepseek').NO_PROXY).toBeUndefined()

    service.setOwnRelayUrl(null)
    expect(service.agentEnv().NO_PROXY).toBe('.corp.local,localhost,127.0.0.1,::1')
  })
})
it.skipIf(process.platform === 'win32')(
  'keeps explicit command precedence and ignores relative tool paths after a failed Mac login shell',
  async () => {
    const home = await mkdtemp(path.join(os.tmpdir(), 'tutti-tools-'))
    try {
      const local = path.join(home, '.local/bin')
      const node = path.join(home, '.nvm/versions/node/v22.12.1/bin')
      const newer = path.join(home, '.nvm/versions/node/v24.1.1/bin')
      const fnm = path.join(
        home,
        'Library/Application Support/fnm/node-versions/v24.1.1/installation/bin',
      )
      const bun = path.join(home, 'custom bun')
      const alias = path.join(home, '.nvm/alias')
      for (const dir of [local, node, newer, fnm, path.join(bun, 'bin'), alias])
        await mkdir(dir, { recursive: true })
      await writeFile(path.join(alias, 'default'), '22\n')
      const { env } = await resolveShellEnvironment({
        platform: 'darwin',
        nodeRuntime: { command: process.execPath, env: {} },
        baseEnv: {
          HOME: home,
          PATH: '/usr/bin:/bin',
          SHELL: path.join(home, 'missing'),
          PNPM_HOME: 'relative',
          BUN_INSTALL: bun,
        },
      })
      const paths = env.PATH!.split(':')
      expect(paths.slice(0, 2)).toEqual(['/usr/bin', '/bin'])
      expect(paths).toContain(local)
      expect(paths).toContain(node)
      expect(paths).toContain(fnm)
      expect(paths).toContain(path.join(bun, 'bin'))
      expect(paths.indexOf(node)).toBeLessThan(paths.indexOf(newer))
      expect(paths).not.toContain('relative')
      expect(paths).not.toContain('')
    } finally {
      await rm(home, { recursive: true, force: true })
    }
  },
)

it.skipIf(process.platform === 'win32')(
  'discovers active n and npm prefixes on Linux without displacing explicit commands',
  async () => {
    const home = await mkdtemp(path.join(os.tmpdir(), 'tutti-prefix-'))
    try {
      const n = path.join(home, 'custom n')
      const npm = path.join(home, 'packages')
      for (const root of [n, npm, path.join(home, 'n')])
        await mkdir(path.join(root, 'bin'), { recursive: true })
      const { env } = await resolveShellEnvironment({
        platform: 'linux',
        nodeRuntime: { command: process.execPath, env: {} },
        baseEnv: {
          HOME: home,
          SHELL: path.join(home, 'missing'),
          PATH: '/usr/bin',
          N_PREFIX: n,
          npm_config_prefix: npm,
          NPM_CONFIG_PREFIX: 'relative',
        },
      })
      const paths = env.PATH!.split(':')
      expect(paths[0]).toBe('/usr/bin')
      expect(paths).toContain(path.join(n, 'bin'))
      expect(paths).toContain(path.join(npm, 'bin'))
      expect(paths).toContain(path.join(home, 'n/bin'))
      expect(paths).not.toContain('relative/bin')
    } finally {
      await rm(home, { recursive: true, force: true })
    }
  },
)

it('discovers Windows npm shims without overriding inherited commands', async () => {
  const prefix = 'D:\\Tutti Tools'
  const { env } = await resolveShellEnvironment({
    platform: 'win32',
    nodeRuntime: { command: process.execPath, env: {} },
    baseEnv: { Path: 'C:\\Windows', npm_config_prefix: prefix },
    toolchainFs: {
      isDir: async (dir) => dir === prefix,
      isFile: async () => false,
      readDir: async () => [],
    },
  })
  expect(env.PATH ?? env.Path).toBe('C:\\Windows;' + prefix)
})
