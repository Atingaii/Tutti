import { mkdir, mkdtemp, rename, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { expect, it } from 'vitest'
import { ReleaseNotesCache } from './release-notes-cache'

it('merges and persists writes made while the release notes file could not be read', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'tutti-release-cache-'))
  const file = path.join(root, 'notes.json')
  const saved = path.join(root, 'previous.json')
  const entry = {
    version: '1.0.0',
    body: 'first',
    htmlUrl: 'https://example.test',
    publishedAt: null,
    etag: null,
    source: 'github' as const,
  }
  try {
    await new ReleaseNotesCache(file).set(entry)
    await rename(file, saved)
    await mkdir(file)
    const cache = new ReleaseNotesCache(file)
    await cache.set({ ...entry, version: '1.1.0', body: 'second' })
    await cache.touch('1.1.0', { etag: '"second"' })
    await rm(file, { recursive: true })
    await rename(saved, file)
    expect((await cache.get('1.0.0'))?.body).toBe('first')
    await cache.flush()
    const reopened = new ReleaseNotesCache(file)
    expect((await reopened.get('1.0.0'))?.body).toBe('first')
    expect(await reopened.get('1.1.0')).toMatchObject({ body: 'second', etag: '"second"' })
  } finally {
    await rm(root, { recursive: true, force: true })
  }
})
