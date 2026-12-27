import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import net from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { describe, expect, it, vi } from 'vitest'
import { NotRunning } from './control'
import { claimControlSocket, controlLockPath } from './control-socket'

describe.skipIf(process.platform === 'win32')('daemon control lock ownership', () => {
  it('keeps a same-PID lock while another daemon responds, then recovers the stale lock', async () => {
    const folder = await mkdtemp(path.join(os.tmpdir(), 'tutti-lock-'))
    const socket = path.join(folder, 'control.sock')
    const lock = controlLockPath(socket)
    const original = JSON.stringify({
      pid: 1,
      owner: 'previous-owner',
      createdAt: 1,
      bootId: 'same-boot',
      procStart: '11',
    })
    const contender = {
      pid: 1,
      owner: 'next-owner',
      readBootId: async () => 'same-boot',
      readProcessIdentity: async () => ({ start: '22', zombie: false }),
      directBind: true,
    }
    const serve = vi.fn(async (filename: string) => {
      const server = net.createServer()
      await new Promise<void>((resolve, reject) => {
        server.once('error', reject)
        server.listen(filename, resolve)
      })
      return { close: async () => server[Symbol.asyncDispose]() }
    })
    try {
      await writeFile(lock, original)
      await expect(
        claimControlSocket(socket, serve, { ...contender, probeStatus: async () => 1 }),
      ).rejects.toMatchObject({ name: 'AlreadyRunning', pid: 1 })
      expect(await readFile(lock, 'utf8')).toBe(original)
      expect(serve).not.toHaveBeenCalled()

      const claimed = await claimControlSocket(socket, serve, {
        ...contender,
        probeStatus: async () => {
          throw new NotRunning()
        },
      })
      try {
        expect(JSON.parse(await readFile(lock, 'utf8'))).toMatchObject({ owner: 'next-owner' })
      } finally {
        await claimed.release()
      }
      await expect(readFile(lock)).rejects.toMatchObject({ code: 'ENOENT' })
    } finally {
      await rm(folder, { recursive: true, force: true })
    }
  })
})
