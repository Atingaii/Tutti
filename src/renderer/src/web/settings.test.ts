// Boundary tests for WebSettings delegation under headless daemon webRemoteAdmin authorization.

import { describe, expect, it, vi } from 'vitest'
import {
  hostSettingsPart,
  type HostAdminEvent,
  type HostSettingsPart,
} from '@shared/remote/host-admin'
import type { LinkState } from '@shared/remote/link'
import { DEFAULT_SETTINGS } from '@shared/settings'
import { WebSettings, type SettingsLink } from './settings'

function memoryStorage() {
  const map = new Map<string, string>()
  return {
    getItem: (key: string) => map.get(key) ?? null,
    setItem: (key: string, value: string) => {
      map.set(key, value)
    },
  }
}

function createFakeSettingsLink(initialPart: HostSettingsPart) {
  let hostPart = structuredClone(initialPart)
  const adminListeners = new Set<(event: HostAdminEvent) => void>()
  const stateListeners = new Set<(state: LinkState) => void>()

  const request = vi.fn(async (method: string, params: unknown) => {
    if (method === 'settings.get') return structuredClone(hostPart)
    if (method === 'settings.update') {
      const patch = (params as { patch: Record<string, unknown> }).patch
      const remotePatch = patch.remote as Record<string, unknown> | undefined
      if (remotePatch) {
        hostPart = {
          ...hostPart,
          remote: { ...hostPart.remote, ...remotePatch } as HostSettingsPart['remote'],
        }
      }
      return structuredClone(hostPart)
    }
    throw new Error(`unexpected method ${method}`)
  })

  const link: SettingsLink = {
    request,
    onAdminEvent: (listener) => {
      adminListeners.add(listener)
      return () => adminListeners.delete(listener)
    },
    onState: (listener) => {
      stateListeners.add(listener)
      return () => stateListeners.delete(listener)
    },
  }

  return {
    link,
    request,
    emitState: (state: LinkState) => {
      for (const listener of stateListeners) listener(state)
    },
    emitAdmin: (event: HostAdminEvent) => {
      for (const listener of adminListeners) listener(event)
    },
  }
}

describe('shared browser storage', () => {
  it('keeps the terminal font on this browser across host changes and can reset it', async () => {
    const host = hostSettingsPart(DEFAULT_SETTINGS)
    const { link, request, emitAdmin } = createFakeSettingsLink(host)
    const storage = memoryStorage()
    const settings = new WebSettings(storage)
    settings.attach(link)
    settings.takeHost(host)
    await settings.update({ terminal: { fontFamily: 'JetBrains Mono' } })
    emitAdmin({ type: 'settings.changed', settings: host })
    expect(settings.current().terminal.fontFamily).toBe('JetBrains Mono')
    const next = new WebSettings(storage)
    expect(next.current().terminal.fontFamily).toBe('JetBrains Mono')
    await next.update({ terminal: { fontFamily: null } })
    expect(new WebSettings(storage).current().terminal.fontFamily).toBeUndefined()
    expect(request).not.toHaveBeenCalled()
  })

  it('ignores invalid terminal font names from older browser data', () => {
    const storage = memoryStorage()
    storage.setItem(
      'kettu.settings',
      JSON.stringify({ terminal: { fontFamily: 'Bad\nfont', fontSize: 15 } }),
    )
    const settings = new WebSettings(storage).current()
    expect(settings.terminal.fontFamily).toBeUndefined()
    expect(settings.terminal.fontSize).toBe(15)
  })

  it('keeps power saving in this browser across host changes and reloads', async () => {
    const host = hostSettingsPart(DEFAULT_SETTINGS)
    const { link, request, emitAdmin } = createFakeSettingsLink(host)
    const storage = memoryStorage()
    const settings = new WebSettings(storage)
    settings.attach(link)
    settings.takeHost(host)
    expect(settings.current().appearance.powerSaving).toBe(false)
    await settings.update({ appearance: { powerSaving: true } })
    emitAdmin({ type: 'settings.changed', settings: host })
    expect(request).not.toHaveBeenCalled()
    expect(settings.current().appearance.powerSaving).toBe(true)
    expect(new WebSettings(storage).current().appearance.powerSaving).toBe(true)
    expect(new WebSettings(memoryStorage()).current().appearance.powerSaving).toBe(false)
  })

  it('keeps reply usage display local across host refreshes and reloads', async () => {
    const host = hostSettingsPart(DEFAULT_SETTINGS)
    const { link, request, emitAdmin } = createFakeSettingsLink(host)
    const storage = memoryStorage()
    const settings = new WebSettings(storage, 10)
    settings.attach(link)
    settings.takeHost(host)
    expect(settings.current().usage.turnDisplay).toBe('cost')
    await settings.update({ usage: { turnDisplay: 'tokens' } })
    emitAdmin({ type: 'settings.changed', settings: host })
    expect(settings.current().usage.turnDisplay).toBe('tokens')
    await settings.update({ usage: { turnDisplay: 'both' } })
    expect(request).not.toHaveBeenCalled()
    expect(new WebSettings(storage).current().usage.turnDisplay).toBe('both')
    storage.setItem('kettu.settings', JSON.stringify({ usage: { turnDisplay: 'invalid' } }))
    expect(new WebSettings(storage).current().usage.turnDisplay).toBe('cost')
  })

  it('keeps unrelated changes made by another tab while ignoring stored host keys', async () => {
    const storage = memoryStorage()
    const first = new WebSettings(storage)
    const second = new WebSettings(storage)
    await first.update({ appearance: { textSize: 'large' } })
    const local = JSON.parse(storage.getItem('kettu.settings')!)
    storage.setItem(
      'kettu.settings',
      JSON.stringify({ ...local, remote: { webRemoteAdmin: true } }),
    )
    await second.update({ appearance: { theme: 'dark' } })
    const after = new WebSettings(storage).current()
    expect(after.appearance).toMatchObject({ textSize: 'large', theme: 'dark' })
    expect(after.remote.webRemoteAdmin).toBe(DEFAULT_SETTINGS.remote.webRemoteAdmin)
  })

  it('retains unsaved local changes if storage is temporarily full', async () => {
    const storage = memoryStorage()
    const write = storage.setItem
    const settings = new WebSettings(storage)
    storage.setItem = () => {
      throw new Error('full')
    }
    await settings.update({ appearance: { textSize: 'large' } })
    storage.setItem = write
    await settings.update({ appearance: { theme: 'dark' } })
    expect(new WebSettings(storage).current().appearance).toMatchObject({
      textSize: 'large',
      theme: 'dark',
    })
  })
})

describe('WebSettings webRemoteAdmin delegation (#4426)', () => {
  it('does not reinstate a delegated permission from a late edit response', async () => {
    const revoked = hostSettingsPart(DEFAULT_SETTINGS)
    const authorized = { ...revoked, remote: { ...revoked.remote, webRemoteAdmin: true } }
    const { link, emitAdmin } = createFakeSettingsLink(authorized)
    const settings = new WebSettings(memoryStorage(), 10)
    settings.attach(link)
    settings.takeHost(authorized)
    const edit = settings.update({ remote: { discoverable: true } })
    emitAdmin({ type: 'settings.changed', settings: revoked })
    await edit
    await expect(settings.update({ remote: { relay: true } })).rejects.toThrow('remote.relay')
  })

  it('keeps a revocation that arrived while reconnecting and reading permissions', async () => {
    const revoked = hostSettingsPart(DEFAULT_SETTINGS)
    const authorized = { ...revoked, remote: { ...revoked.remote, webRemoteAdmin: true } }
    const { link, request, emitAdmin, emitState } = createFakeSettingsLink(authorized)
    const settings = new WebSettings(memoryStorage(), 10)
    settings.attach(link)
    settings.takeHost(authorized)
    emitState({
      kind: 'connected',
      welcome: {
        type: 'welcome',
        protocol: 4,
        host: { name: 'Remote', platform: 'linux', version: '1' },
        features: [],
        role: 'owner',
        device: { id: 'a'.repeat(32), name: 'Browser' },
        terminal: false,
        addresses: [],
      },
    })
    emitAdmin({ type: 'settings.changed', settings: revoked })
    await Promise.resolve()
    expect(settings.current().remote.webRemoteAdmin).toBe(false)
    await expect(settings.update({ remote: { relay: true } })).rejects.toThrow('remote.relay')
    expect(request).toHaveBeenCalledOnce()
  })

  it('blocks relay, ownRelayEnabled, and discoverable writes while webRemoteAdmin is off', async () => {
    const basePart = hostSettingsPart(DEFAULT_SETTINGS)
    const { link, request } = createFakeSettingsLink(basePart)
    const settings = new WebSettings(memoryStorage(), 10)
    settings.attach(link)
    settings.takeHost(basePart)

    for (const patch of [
      { remote: { relay: false } },
      { remote: { ownRelayEnabled: true } },
      { remote: { discoverable: false } },
      { remote: { webRemoteAdmin: true } },
    ]) {
      await expect(settings.update(patch)).rejects.toThrow(
        'Only the host itself can change these settings:',
      )
    }
    expect(request).not.toHaveBeenCalled()
  })

  it('forwards relay, ownRelayEnabled, and discoverable when webRemoteAdmin is enabled while keeping other host keys locked', async () => {
    const authorized = hostSettingsPart({
      ...DEFAULT_SETTINGS,
      remote: {
        ...DEFAULT_SETTINGS.remote,
        ownRelay: { url: 'https://relay.example.com', pin: null },
        webRemoteAdmin: true,
      },
    })
    const { link, request, emitAdmin } = createFakeSettingsLink(authorized)
    const storage = memoryStorage()
    const settings = new WebSettings(storage, 10)
    settings.attach(link)
    settings.takeHost(authorized)

    // Delegated keys go to the host; client-only relayPreference stays in browser storage.
    const next = await settings.update({
      remote: {
        relay: false,
        ownRelayEnabled: true,
        discoverable: false,
        relayPreference: 'official:gz-1',
      },
    })
    expect(request).toHaveBeenCalledWith('settings.update', {
      patch: {
        remote: {
          relay: false,
          ownRelayEnabled: true,
          discoverable: false,
        },
      },
    })
    expect(next.remote.relay).toBe(false)
    expect(next.remote.ownRelayEnabled).toBe(true)
    expect(next.remote.discoverable).toBe(false)
    expect(next.remote.relayPreference).toBe('official:gz-1')

    // Non-delegated host-security keys remain rejected before any network call.
    request.mockClear()
    for (const forbidden of [
      { remote: { webRemoteAdmin: false } },
      { remote: { enabled: false } },
      { remote: { terminal: false } },
      { remote: { direct: { web: true } } },
      { remote: { preventSleep: 'always' as const } },
      { cloud: { enabled: false } },
    ]) {
      await expect(settings.update(forbidden)).rejects.toThrow(
        'Only the host itself can change these settings:',
      )
    }
    expect(request).not.toHaveBeenCalled()

    // Live settings.changed disabling webRemoteAdmin immediately re-locks delegated keys.
    emitAdmin({
      type: 'settings.changed',
      settings: {
        ...authorized,
        remote: { ...authorized.remote, webRemoteAdmin: false },
      },
    })
    expect(settings.current().remote.webRemoteAdmin).toBe(false)
    await expect(settings.update({ remote: { relay: true } })).rejects.toThrow(
      'Only the host itself can change these settings: remote.relay',
    )
    expect(request).not.toHaveBeenCalled()
  })
})
