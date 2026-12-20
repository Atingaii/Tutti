import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  parseCodebuddyBillingTime,
  parseCodebuddyPackageExpiries,
  readCodebuddyUsage,
  resolveCodebuddyOrigin,
} from './codebuddy'
import { codebuddyCredentialFile, codebuddyLogoutMarkerFile } from '../codebuddy/credentials'
import { askVendor, readerOpen, UsageReadError, type SignInPlace } from './stored-sign-in'

const SECRET = 'sk-stored-secret-123'

function place(fetch: typeof globalThis.fetch): SignInPlace {
  return { env: {}, home: '/nowhere', platform: 'linux', now: 1_000, fetch }
}

function reply(body: string, status = 200): typeof globalThis.fetch {
  return vi.fn(async () => new Response(body, { status })) as unknown as typeof globalThis.fetch
}

describe('askVendor', () => {
  it('refuses an origin that is not listed before sending anything', async () => {
    const fetch = reply('{}')
    for (const url of ['https://evil.example/usage', 'http://api.vendor.test/usage', 'not a url']) {
      await expect(
        askVendor(
          {
            vendor: 'Vendor',
            origins: ['https://api.vendor.test'],
            url,
            headers: { authorization: `Bearer ${SECRET}` },
          },
          place(fetch),
        ),
      ).rejects.toThrow(UsageReadError)
    }
    expect(fetch).not.toHaveBeenCalled()
  })

  it('sends the credential only to the listed endpoint, with redirects refused', async () => {
    const fetch = reply('{"ok":true}')
    const body = await askVendor(
      {
        vendor: 'Vendor',
        origins: ['https://api.vendor.test'],
        url: 'https://api.vendor.test/usage',
        headers: { authorization: `Bearer ${SECRET}` },
      },
      place(fetch),
    )
    expect(body).toEqual({ ok: true })
    const [url, init] = vi.mocked(fetch).mock.calls[0]!
    expect(url).toBe('https://api.vendor.test/usage')
    expect(init?.redirect).toBe('error')
  })

  it('never puts the answer or the credential into its errors', async () => {
    const echoed = `{"error":"bad token ${SECRET}"}`
    for (const fetch of [
      reply(echoed, 401),
      reply(echoed, 500),
      reply(`not json ${SECRET}`),
      vi.fn(async () => {
        throw new TypeError(`fetch failed for ${SECRET}`)
      }) as unknown as typeof globalThis.fetch,
    ]) {
      const error = await askVendor(
        {
          vendor: 'Vendor',
          origins: ['https://api.vendor.test'],
          url: 'https://api.vendor.test/usage',
          headers: { authorization: `Bearer ${SECRET}` },
        },
        place(fetch),
      ).catch((caught: unknown) => caught)
      expect(error).toBeInstanceOf(UsageReadError)
      expect(String((error as Error).message)).not.toContain(SECRET)
      expect(JSON.stringify(error)).not.toContain(SECRET)
    }
  })

  it('refuses an answer larger than the bound', async () => {
    const fetch = reply(JSON.stringify({ padding: 'x'.repeat(70 * 1024) }))
    await expect(
      askVendor(
        {
          vendor: 'Vendor',
          origins: ['https://api.vendor.test'],
          url: 'https://api.vendor.test/usage',
          headers: {},
        },
        place(fetch),
      ),
    ).rejects.toThrow("Vendor's usage reply could not be read")
  })
})

describe('readerOpen', () => {
  it('opens on the checked version and later ones', () => {
    const reader = { version: '2.6.2', read: vi.fn() }
    expect(readerOpen(reader, '2.6.2')).toBe(true)
    expect(readerOpen(reader, '2.6.3')).toBe(true)
    expect(readerOpen(reader, '3.0.0')).toBe(true)
    expect(readerOpen(reader, '2.6.1')).toBe(false)
    expect(readerOpen(reader, null)).toBe(false)
    const devin = { version: '3000.11.228', read: vi.fn() }
    expect(readerOpen(devin, '3000.12.1')).toBe(true)
    expect(readerOpen(devin, '3000.11.200')).toBe(false)
  })
})

describe('Codebuddy Code stored sign-in usage reader (#7735)', () => {
  const tempDirs: string[] = []
  const NOW = Date.UTC(2026, 11, 20, 8, 0, 0) // 2026-12-20 16:00:00 UTC+8

  afterEach(async () => {
    while (tempDirs.length > 0) {
      const dir = tempDirs.pop()!
      await rm(dir, { recursive: true, force: true })
    }
  })

  async function writeCodebuddyCreds(
    payload: unknown,
    options?: { logoutMarker?: boolean; platform?: 'darwin' | 'linux' | 'win32' },
  ): Promise<{ home: string; platform: 'darwin' | 'linux' | 'win32'; authFile: string }> {
    const home = await mkdtemp(path.join(os.tmpdir(), 'kettu-codebuddy-usage-'))
    tempDirs.push(home)
    const platform = options?.platform ?? 'linux'
    const authFile = codebuddyCredentialFile({}, home, platform)
    await mkdir(path.dirname(authFile), { recursive: true })
    await writeFile(
      authFile,
      typeof payload === 'string' ? payload : JSON.stringify(payload),
      'utf8',
    )
    if (options?.logoutMarker) {
      await writeFile(codebuddyLogoutMarkerFile(authFile), 'logout-marker', 'utf8')
    }
    return { home, platform, authFile }
  }

  it('validates Codebuddy origins strictly and parses Beijing-time and epoch billing timestamps', () => {
    expect(resolveCodebuddyOrigin('www.codebuddy.cn')).toBe('https://www.codebuddy.cn')
    expect(resolveCodebuddyOrigin('WWW.CODEBUDDY.AI.')).toBe('https://www.codebuddy.ai')
    expect(resolveCodebuddyOrigin('copilot.tencent.com')).toBe('https://copilot.tencent.com')
    expect(resolveCodebuddyOrigin('sub.codebuddy.ai')).toBe('https://sub.codebuddy.ai')
    expect(resolveCodebuddyOrigin('evil-codebuddy.ai')).toBeNull()
    expect(resolveCodebuddyOrigin('codebuddy.ai:8443')).toBeNull()
    expect(resolveCodebuddyOrigin('https://www.codebuddy.ai')).toBeNull()
    expect(resolveCodebuddyOrigin('')).toBeNull()
    expect(resolveCodebuddyOrigin(null)).toBeNull()

    // 2026-12-31 23:59:59 UTC+8 == 2026-12-31T15:59:59Z
    expect(parseCodebuddyBillingTime('2026-12-31 23:59:59')).toBe(
      Date.UTC(2026, 11, 31, 15, 59, 59),
    )
    expect(parseCodebuddyBillingTime('2026-02-31 23:59:59')).toBeNull()
    expect(parseCodebuddyBillingTime(1_798_732_799)).toBe(1_798_732_799_000)
    expect(parseCodebuddyBillingTime(1_798_732_799_000)).toBe(1_798_732_799_000)
    expect(parseCodebuddyBillingTime('1798732799000')).toBe(1_798_732_799_000)
    expect(parseCodebuddyBillingTime('2026-12-31T15:59:59Z')).toBe(
      Date.UTC(2026, 11, 31, 15, 59, 59),
    )
    expect(parseCodebuddyBillingTime(0)).toBeNull()
    expect(parseCodebuddyBillingTime('')).toBeNull()
  })

  it('reads personal plan credits and earliest non-slice package expiry date across free and paid packages', async () => {
    const { home, platform } = await writeCodebuddyCreds({
      auth: {
        accessToken: SECRET,
        domain: 'www.codebuddy.ai',
        expiresAt: NOW + 3_600_000,
      },
      account: {
        uid: 'u-100',
        nickname: 'Alice',
      },
    })

    const calls: { url: string; headers: Headers; body: unknown }[] = []
    const fetch = vi.fn(async (input: string | URL | Request, init?: RequestInit) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
      const headers = new Headers(init?.headers)
      const body = init?.body ? JSON.parse(String(init.body)) : null
      calls.push({ url, headers, body })

      if (url === 'https://www.codebuddy.ai/billing/meter/get-user-resource-summary') {
        return new Response(
          JSON.stringify({
            code: 0,
            data: {
              SubscriptionPackageName: 'Pro',
              IsPaidUser: true,
              Packages: [
                {
                  PackageCode: 'TCACA_code_002_AkiJS3ZHF5',
                  CycleTotalCapacity: '1000',
                  CycleRemainCapacity: '650.5',
                  CycleUsedCapacity: '349.5',
                },
                {
                  PackageCode: 'TCACA_code_006_DbXS0lrypC',
                  CycleTotalCapacity: '200',
                  CycleRemainCapacity: '100',
                  CycleUsedCapacity: '100',
                },
              ],
            },
          }),
          { status: 200 },
        )
      }
      if (url === 'https://www.codebuddy.ai/billing/meter/get-user-resource-free-packages') {
        return new Response(
          JSON.stringify({
            code: 0,
            data: {
              Accounts: [
                // Daily slice resource must be excluded from expiry tracking.
                {
                  ResourceId: 'slice-1',
                  CapacityType: 4,
                  SlicePeriodUsageDetails: [{ used: 1 }],
                  CapacitySizePrecise: '50',
                  CapacityRemainPrecise: '40',
                  ExpiredTime: '2026-12-20 23:59:59',
                },
                // Gift package expiring later.
                {
                  ResourceId: 'gift-1',
                  CapacitySizePrecise: '200',
                  CapacityRemainPrecise: '100',
                  DeductionEndTime: '2027-01-15 23:59:59',
                },
                // Placeholder far-future expiry treated as never expiring.
                {
                  ResourceId: 'forever-1',
                  CapacitySizePrecise: '10',
                  CapacityRemainPrecise: '10',
                  ExpiredTime: '2049-12-31 23:59:59',
                },
              ],
            },
          }),
          { status: 200 },
        )
      }
      if (url === 'https://www.codebuddy.ai/billing/meter/get-user-resource-paid-packages') {
        return new Response(
          JSON.stringify({
            code: 0,
            data: {
              Accounts: [
                // Duplicate of gift-1 must be deduped by ResourceId.
                {
                  ResourceId: 'gift-1',
                  CapacitySizePrecise: '200',
                  CapacityRemainPrecise: '100',
                  DeductionEndTime: '2026-12-22 23:59:59',
                },
                // Monthly subscription: resource expires in 2035, but current cycle ends Dec 31.
                {
                  ResourceId: 'pro-1',
                  CycleCapacityRemainPrecise: '650.5',
                  ExpiredTime: '2035-12-31 23:59:59',
                  CycleEndTime: '2026-12-31 23:59:59',
                },
              ],
            },
          }),
          { status: 200 },
        )
      }
      return new Response('{}', { status: 404 })
    }) as unknown as typeof globalThis.fetch

    const usage = await readCodebuddyUsage({ env: {}, home, platform, now: NOW, fetch })
    const expectedExpiry = Date.UTC(2026, 11, 31, 15, 59, 59)

    expect(calls.map((c) => c.url)).toEqual([
      'https://www.codebuddy.ai/billing/meter/get-user-resource-summary',
      'https://www.codebuddy.ai/billing/meter/get-user-resource-free-packages',
      'https://www.codebuddy.ai/billing/meter/get-user-resource-paid-packages',
    ])
    for (const call of calls) {
      expect(call.headers.get('authorization')).toBe(`Bearer ${SECRET}`)
      expect(call.headers.get('x-user-id')).toBe('u-100')
      expect(call.headers.get('x-domain')).toBe('www.codebuddy.ai')
      expect(call.headers.get('x-product')).toBe('SaaS')
    }
    expect(usage).toEqual({
      tier: 'Codebuddy Pro',
      limits: [
        {
          window: 'monthly',
          label: 'Monthly',
          usedPercent: (449.5 / 1200) * 100,
          resetsAt: expectedExpiry,
          state: 'ok',
          observedAt: NOW,
          amount: { used: 449.5, total: 1200, unit: 'credits' },
        },
      ],
      balances: [
        {
          label: 'Balance',
          amount: 750.5,
          currency: 'credits',
          expiresAt: expectedExpiry,
        },
      ],
    })
  })

  it('degrades gracefully to summary credits when package detail lookup fails', async () => {
    const { home, platform } = await writeCodebuddyCreds({
      auth: { accessToken: SECRET, domain: 'www.codebuddy.cn' },
      account: { uid: 42 },
    })

    const fetch = vi.fn(async (input: string | URL | Request) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
      if (url.endsWith('/get-user-resource-summary')) {
        return new Response(
          JSON.stringify({
            code: 0,
            data: {
              SubscriptionPackageName: '体验版',
              IsPaidUser: false,
              Packages: [
                {
                  PackageCode: 'TCACA_code_008_cfWoLwvjU4',
                  CycleTotalCapacity: 100,
                  CycleRemainCapacity: 60,
                  CycleUsedCapacity: 40,
                },
              ],
            },
          }),
          { status: 200 },
        )
      }
      return new Response('{"code":500}', { status: 500 })
    }) as unknown as typeof globalThis.fetch

    const usage = await readCodebuddyUsage({ env: {}, home, platform, now: NOW, fetch })
    expect(usage).toEqual({
      tier: 'Codebuddy 体验版',
      limits: [
        {
          window: 'monthly',
          label: 'Monthly',
          usedPercent: 40,
          resetsAt: null,
          state: 'ok',
          observedAt: NOW,
          amount: { used: 40, total: 100, unit: 'credits' },
        },
      ],
      balances: [{ label: 'Balance', amount: 60, currency: 'credits' }],
    })
  })

  it('reads enterprise finite quota with cycleEndTime expiry and unlimited enterprise plans', async () => {
    const { home, platform } = await writeCodebuddyCreds({
      auth: { accessToken: SECRET, domain: 'copilot.tencent.com' },
      account: { uid: 'ent-user', enterpriseId: 'ent-99' },
    })

    const finiteFetch = vi.fn(async (input: string | URL | Request, init?: RequestInit) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url
      const headers = new Headers(init?.headers)
      expect(url).toBe('https://copilot.tencent.com/v2/billing/meter/get-enterprise-user-usage')
      expect(headers.get('x-enterprise-id')).toBe('ent-99')
      expect(headers.get('x-tenant-id')).toBe('ent-99')
      return new Response(
        JSON.stringify({
          code: 0,
          data: {
            limit_num: '500',
            used_num: '125',
            cycleEndTime: '2026-12-31 23:59:59',
          },
        }),
        { status: 200 },
      )
    }) as unknown as typeof globalThis.fetch

    const expectedExpiry = Date.UTC(2026, 11, 31, 15, 59, 59)
    const finiteUsage = await readCodebuddyUsage({
      env: {},
      home,
      platform,
      now: NOW,
      fetch: finiteFetch,
    })
    expect(finiteUsage).toEqual({
      limits: [
        {
          window: 'monthly',
          label: 'Monthly',
          usedPercent: 25,
          resetsAt: expectedExpiry,
          state: 'ok',
          observedAt: NOW,
          amount: { used: 125, total: 500, unit: 'credits' },
        },
      ],
      balances: [{ label: 'Balance', amount: 375, currency: 'credits', expiresAt: expectedExpiry }],
    })

    const unlimitedFetch = reply(JSON.stringify({ code: 0, data: { limitNum: -1, credit: 42 } }))
    const unlimitedUsage = await readCodebuddyUsage({
      env: {},
      home,
      platform,
      now: NOW,
      fetch: unlimitedFetch,
    })
    expect(unlimitedUsage).toEqual({
      limits: [
        {
          window: 'unlimited',
          label: 'Unlimited',
          usedPercent: 0,
          resetsAt: null,
          state: 'ok',
          observedAt: NOW,
        },
      ],
      balances: [],
    })
  })

  it('enforces logout marker, domain allowlist, expiry, encryption, and API-key isolation without leaking secrets', async () => {
    const fetch = reply('{}')

    // 1. Logout marker present -> treated as signed out without reading or sending token.
    const loggedOut = await writeCodebuddyCreds(
      { auth: { accessToken: SECRET, domain: 'www.codebuddy.ai' }, account: { uid: 'u1' } },
      { logoutMarker: true },
    )
    await expect(
      readCodebuddyUsage({
        env: {},
        home: loggedOut.home,
        platform: loggedOut.platform,
        now: NOW,
        fetch,
      }),
    ).rejects.toThrow(/not signed in/i)

    // 2. Untrusted domain -> refused before any network request.
    const badDomain = await writeCodebuddyCreds({
      auth: { accessToken: SECRET, domain: 'evil.example.com' },
      account: { uid: 'u1' },
    })
    await expect(
      readCodebuddyUsage({
        env: {},
        home: badDomain.home,
        platform: badDomain.platform,
        now: NOW,
        fetch,
      }),
    ).rejects.toThrow(UsageReadError)

    // 3. Expired access token -> refused without refreshing or sending token.
    const expired = await writeCodebuddyCreds({
      auth: {
        accessToken: SECRET,
        domain: 'www.codebuddy.ai',
        lastRefreshTime: NOW - 7_200_000,
        expiresIn: 3600,
      },
      account: { uid: 'u1' },
    })
    await expect(
      readCodebuddyUsage({
        env: {},
        home: expired.home,
        platform: expired.platform,
        now: NOW,
        fetch,
      }),
    ).rejects.toThrow(/expired/i)

    // 4. Encrypted WorkBuddy envelope -> storedUnreadable without crashing.
    const encrypted = await writeCodebuddyCreds({
      auth: { accessToken: { $wbEncrypted: 'ciphertext' }, domain: 'www.codebuddy.ai' },
      account: { uid: 'u1' },
    })
    await expect(
      readCodebuddyUsage({
        env: {},
        home: encrypted.home,
        platform: encrypted.platform,
        now: NOW,
        fetch,
      }),
    ).rejects.toThrow(/could not be read/i)

    // 5. Key-only / in-memory env overrides -> refused before touching global auth file.
    for (const env of [
      { CODEBUDDY_CREDENTIALS_IN_MEMORY: '1' },
      { CODEBUDDY_API_KEY: 'cb-key' },
      { CODEBUDDY_AUTH_TOKEN: 'cb-tok' },
    ]) {
      await expect(
        readCodebuddyUsage({
          env,
          home: loggedOut.home,
          platform: loggedOut.platform,
          now: NOW,
          fetch,
        }),
      ).rejects.toThrow(/API key/i)
    }

    expect(fetch).not.toHaveBeenCalled()

    // 6. Business error never leaks the access token or echoed response text.
    const valid = await writeCodebuddyCreds({
      auth: { accessToken: SECRET, domain: 'www.codebuddy.ai' },
      account: { uid: 'u1' },
    })
    const err = await readCodebuddyUsage({
      env: {},
      home: valid.home,
      platform: valid.platform,
      now: NOW,
      fetch: reply(JSON.stringify({ code: 40001, msg: `invalid ${SECRET}` })),
    }).catch((caught: unknown) => caught)
    expect(err).toBeInstanceOf(UsageReadError)
    expect(String((err as Error).message)).not.toContain(SECRET)

    // 7. parseCodebuddyPackageExpiries rejects non-zero envelope codes cleanly.
    expect(parseCodebuddyPackageExpiries([{ code: 1, msg: 'err' }], NOW)).toBeNull()
  })
})
