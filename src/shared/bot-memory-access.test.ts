import { describe, expect, it, vi } from 'vitest'
import {
  guardBotMemoryMutation,
  guardBotMemoryRead,
  resolveBotMemoryAccess,
  resolveBotHomeHostId,
} from './bot-memory-access'
import type { HostConnection } from './remote/hosts'
const ONLINE_CONNECTION: HostConnection = { state: 'online', peer: true }
const OFFLINE_CONNECTION: HostConnection = { state: 'offline', relay: 'host_offline' }
const CONNECTING_CONNECTION: HostConnection = { state: 'connecting' }
const STOPPED_CONNECTION: HostConnection = { state: 'stopped', reason: 'removed' }

describe('bot-memory-access (#6843)', () => {
  describe('resolveBotHomeHostId', () => {
    it('resolves the true remote host for a synthesized offline backup Bot absent from homes', () => {
      const view = { id: 'kettu-host:host-remote-1:bot-alpha' }

      const homeHostId = resolveBotHomeHostId({
        botId: view.id,
        homes: {},
      })

      expect(view.id).toBe('kettu-host:host-remote-1:bot-alpha')
      expect(homeHostId).toBe('host-remote-1')
    })

    it('never degrades a host-scoped Bot key to local null even if homes maps it to null', () => {
      const scopedId = 'kettu-host:host-remote-1:bot-alpha'
      expect(
        resolveBotHomeHostId({
          botId: scopedId,
          homes: { [scopedId]: null },
        }),
      ).toBe('host-remote-1')
    })

    it('resolves an online remote Bot to its owning remote hostId', () => {
      const scopedId = 'kettu-host:host-remote-2:bot-beta'
      expect(
        resolveBotHomeHostId({
          botId: scopedId,
          homes: { [scopedId]: 'host-remote-2' },
        }),
      ).toBe('host-remote-2')
    })

    it('resolves a normal local Bot to null and honors learnedHostId for bare remote IDs', () => {
      expect(
        resolveBotHomeHostId({
          botId: 'bot-local',
          homes: { 'bot-local': null },
        }),
      ).toBeNull()

      expect(
        resolveBotHomeHostId({
          botId: 'bot-bare-remote',
          homes: {},
          learnedHostId: 'host-remote-3',
        }),
      ).toBe('host-remote-3')
    })
  })

  describe('resolveBotMemoryAccess', () => {
    it('classifies an offline backup remote Bot as read-only offline_backup even when absent from homes and hosts', () => {
      const view = { id: 'kettu-host:host-remote-1:bot-alpha' }

      for (const remoteHostConnection of [
        OFFLINE_CONNECTION,
        CONNECTING_CONNECTION,
        STOPPED_CONNECTION,
        ONLINE_CONNECTION,
        null,
      ]) {
        const access = resolveBotMemoryAccess({
          botId: view.id,
          homes: {},
          isLiveBot: false,
          remoteHostConnection,
        })

        expect(access).toEqual({
          homeHostId: 'host-remote-1',
          kind: 'offline_backup',
          isRemote: true,
          isOfflineBackup: true,
          canAccessHost: false,
          canMutateHost: false,
          blockReason: 'offline_backup',
        })
      }
    })

    it('classifies a live remote Bot whose host is offline, connecting, stopped, unknown, or hinted offline as remote_offline', () => {
      const scopedId = 'kettu-host:host-remote-1:bot-alpha'
      const cases: Array<{ connection: HostConnection | null; offlineHint?: boolean }> = [
        { connection: OFFLINE_CONNECTION },
        { connection: CONNECTING_CONNECTION },
        { connection: STOPPED_CONNECTION },
        { connection: null },
        { connection: ONLINE_CONNECTION, offlineHint: true },
      ]

      for (const item of cases) {
        const access = resolveBotMemoryAccess({
          botId: scopedId,
          homes: { [scopedId]: 'host-remote-1' },
          isLiveBot: true,
          remoteHostConnection: item.connection,
          offlineHint: item.offlineHint,
        })

        expect(access).toEqual({
          homeHostId: 'host-remote-1',
          kind: 'remote_offline',
          isRemote: true,
          isOfflineBackup: false,
          canAccessHost: false,
          canMutateHost: false,
          blockReason: 'host_offline',
        })
      }
    })

    it('allows reads and mutations for an online live remote Bot routed to its remote hostId', () => {
      const scopedId = 'kettu-host:host-remote-1:bot-alpha'
      const access = resolveBotMemoryAccess({
        botId: scopedId,
        homes: { [scopedId]: 'host-remote-1' },
        isLiveBot: true,
        remoteHostConnection: ONLINE_CONNECTION,
      })

      expect(access).toEqual({
        homeHostId: 'host-remote-1',
        kind: 'remote_online',
        isRemote: true,
        isOfflineBackup: false,
        canAccessHost: true,
        canMutateHost: true,
        blockReason: null,
      })
    })

    it('allows reads and mutations for a live local Bot routed to null and fails closed when not live', () => {
      expect(
        resolveBotMemoryAccess({
          botId: 'bot-local',
          homes: { 'bot-local': null },
          isLiveBot: true,
        }),
      ).toEqual({
        homeHostId: null,
        kind: 'local',
        isRemote: false,
        isOfflineBackup: false,
        canAccessHost: true,
        canMutateHost: true,
        blockReason: null,
      })

      expect(
        resolveBotMemoryAccess({
          botId: 'bot-local',
          homes: {},
          isLiveBot: false,
        }),
      ).toEqual({
        homeHostId: null,
        kind: 'local',
        isRemote: false,
        isOfflineBackup: false,
        canAccessHost: false,
        canMutateHost: false,
        blockReason: 'host_offline',
      })

      expect(
        resolveBotMemoryAccess({
          botId: 'bot-local',
          homes: { 'bot-local': null },
          isLiveBot: true,
          offlineHint: true,
        }),
      ).toEqual({
        homeHostId: null,
        kind: 'local',
        isRemote: false,
        isOfflineBackup: false,
        canAccessHost: false,
        canMutateHost: false,
        blockReason: 'host_offline',
      })
    })
  })

  describe('guardBotMemoryRead and guardBotMemoryMutation', () => {
    it('prevents reads and writes from reaching local host for offline backup and offline remote Bots', async () => {
      const backupAccess = resolveBotMemoryAccess({
        botId: 'kettu-host:host-remote-1:bot-alpha',
        homes: {},
        isLiveBot: false,
        remoteHostConnection: OFFLINE_CONNECTION,
      })
      const offlineAccess = resolveBotMemoryAccess({
        botId: 'kettu-host:host-remote-1:bot-alpha',
        homes: { 'kettu-host:host-remote-1:bot-alpha': 'host-remote-1' },
        isLiveBot: true,
        remoteHostConnection: OFFLINE_CONNECTION,
      })

      const readSpy = vi.fn(async () => 'should-not-run')
      const mutateSpy = vi.fn(async () => 'should-not-run')

      expect(await guardBotMemoryRead(backupAccess, readSpy)).toEqual({
        executed: false,
        hostId: 'host-remote-1',
        reason: 'offline_backup',
      })
      expect(await guardBotMemoryMutation(backupAccess, mutateSpy)).toEqual({
        executed: false,
        hostId: 'host-remote-1',
        reason: 'offline_backup',
      })
      expect(await guardBotMemoryRead(offlineAccess, readSpy)).toEqual({
        executed: false,
        hostId: 'host-remote-1',
        reason: 'host_offline',
      })
      expect(await guardBotMemoryMutation(offlineAccess, mutateSpy)).toEqual({
        executed: false,
        hostId: 'host-remote-1',
        reason: 'host_offline',
      })
      expect(readSpy).not.toHaveBeenCalled()
      expect(mutateSpy).not.toHaveBeenCalled()
    })

    it('passes the resolved hostId to read and mutation callbacks when reachable', async () => {
      const remoteOnline = resolveBotMemoryAccess({
        botId: 'kettu-host:host-remote-1:bot-alpha',
        homes: { 'kettu-host:host-remote-1:bot-alpha': 'host-remote-1' },
        isLiveBot: true,
        remoteHostConnection: ONLINE_CONNECTION,
      })
      const localLive = resolveBotMemoryAccess({
        botId: 'bot-local',
        homes: { 'bot-local': null },
        isLiveBot: true,
      })

      const remoteRead = await guardBotMemoryRead(remoteOnline, async (hostId) => `read:${hostId}`)
      const remoteWrite = await guardBotMemoryMutation(
        remoteOnline,
        async (hostId) => `write:${hostId}`,
      )
      const localRead = await guardBotMemoryRead(localLive, async (hostId) => `read:${hostId}`)
      const localWrite = await guardBotMemoryMutation(
        localLive,
        async (hostId) => `write:${hostId}`,
      )

      expect(remoteRead).toEqual({
        executed: true,
        hostId: 'host-remote-1',
        value: 'read:host-remote-1',
      })
      expect(remoteWrite).toEqual({
        executed: true,
        hostId: 'host-remote-1',
        value: 'write:host-remote-1',
      })
      expect(localRead).toEqual({
        executed: true,
        hostId: null,
        value: 'read:null',
      })
      expect(localWrite).toEqual({
        executed: true,
        hostId: null,
        value: 'write:null',
      })
    })
  })
})
