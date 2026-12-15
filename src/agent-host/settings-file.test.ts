import { mkdtemp, readdir, rm } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { expect, test } from 'vitest'
import { readSettings, writeSettings } from './settings-file'

test('concurrent settings saves commit complete snapshots in submission order', async () => {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-config-'))
  try {
    const file = path.join(dir, 'agent.json')
    const saves = Array.from({ length: 10 }, (_, n) =>
      writeSettings(file, { n, data: 'x'.repeat((10 - n) * 1000) }),
    )
    const results = await Promise.allSettled(saves)
    expect(results.every((result) => result.status === 'fulfilled')).toBe(true)
    expect(await readSettings(file)).toEqual({ n: 9, data: 'x'.repeat(1000) })
    expect(await readdir(dir)).toEqual(['agent.json'])
  } finally {
    await rm(dir, { recursive: true, force: true })
  }
})
