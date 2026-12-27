import { describe, expect, it, vi } from 'vitest'
import type { PortChannel } from '@shared/port-channel'
import { DeviceDevices } from './device-devices'
import { DeviceRemoteDesktop } from './device-remote-desktop'
import { DeviceTerminal } from './device-terminal'

function pair() {
  const sent: unknown[] = []
  let answer: (message: unknown) => void = () => undefined
  let closed = false
  const port: PortChannel = {
    send: (message) => sent.push(message),
    onMessage: (listener) => {
      answer = listener
    },
    onClose: () => undefined,
    close: () => {
      closed = true
    },
  }
  return {
    port,
    sent,
    reply: (id: number) => answer({ type: 'response', id, result: [] }),
    closed: () => closed,
  }
}

const device = { id: 'viewer', name: 'Viewer' }
const request = (id: number, method: string) => ({
  type: 'request' as const,
  id,
  method,
  params: {},
})

describe('device request ownership', () => {
  for (const method of ['devices.list', 'remoteDesktop.open']) {
    it('reserves a single outstanding ' + method + ' until answered', async () => {
      const host = pair()
      const opts = { device, open: async () => host.port, send: () => {}, log: () => {} }
      const bridge =
        method === 'devices.list'
          ? new DeviceDevices(opts)
          : new DeviceRemoteDesktop({ ...opts, via: () => 'direct' })
      try {
        const message = request(5, method)
        bridge.request(message)
        bridge.request(message)
        await Promise.resolve()
        await Promise.resolve()
        bridge.request(message)
        expect(host.sent).toEqual([message])
        host.reply(5)
        bridge.request(message)
        expect(host.sent).toEqual([message, message])
      } finally {
        bridge.close(null)
      }
    })
  }

  for (const phase of ['opening', 'listing']) {
    it('releases queued terminal requests after a timeout while ' + phase, async () => {
      vi.useFakeTimers()
      const old = pair()
      const fresh = pair()
      const pending = Promise.withResolvers<PortChannel>()
      const answers: unknown[] = []
      let opens = 0
      const terminal = new DeviceTerminal({
        device,
        allowed: () => true,
        open: async () => {
          if (++opens > 1) return fresh.port
          return phase === 'opening' ? pending.promise : old.port
        },
        send: (event) => answers.push(event),
        opened: () => {},
        closed: () => {},
        log: () => {},
      })
      try {
        terminal.request(request(1, 'terminals.list'))
        terminal.request(request(2, 'terminals.list'))
        await vi.advanceTimersByTimeAsync(30_000)
        expect(answers).toMatchObject([
          { type: 'error', id: 1, error: { code: 'host_restarted' } },
          { type: 'error', id: 2, error: { code: 'host_restarted' } },
        ])

        const next = request(3, 'terminals.list')
        terminal.request(next)
        pending.resolve(old.port)
        await vi.advanceTimersByTimeAsync(0)
        old.reply(-1)
        expect(old.closed()).toBe(true)
        expect(fresh.sent).toHaveLength(1)
        fresh.reply(-1)
        expect(fresh.sent[1]).toEqual(next)
        await vi.advanceTimersByTimeAsync(30_000)
        expect(fresh.closed()).toBe(false)
        fresh.reply(3)
        expect(answers).toHaveLength(3)
        expect(answers[2]).toMatchObject({ type: 'response', id: 3 })
      } finally {
        terminal.close(null)
        vi.useRealTimers()
      }
    })
  }
})
