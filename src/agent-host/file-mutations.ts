import { lstat, rename } from 'node:fs/promises'
import type { Platform } from '@shared/platform'
import { HostError } from './errors'
import { t } from './i18n'
import { pathKey } from './paths'

// Both project and host-wide editors can write the same path in the same host process.
const pending = new Map<string, Promise<void>>()

export async function mutateFile<T>(
  path: string,
  platform: Platform,
  run: () => Promise<T>,
): Promise<T> {
  const key = pathKey(path, platform)
  const prior = pending.get(key)
  const { promise, resolve } = Promise.withResolvers<void>()
  pending.set(key, promise)
  try {
    if (prior) await prior
    return await run()
  } finally {
    if (pending.get(key) === promise) pending.delete(key)
    resolve()
  }
}

export function renameWithoutReplacing(
  from: string,
  to: string,
  display: string,
  platform: Platform,
): Promise<void> {
  return mutateFile(to, platform, async () => {
    const there = await lstat(to).catch((error: NodeJS.ErrnoException) => {
      if (error.code === 'ENOENT') return null
      throw error
    })
    if (there) {
      // A case-only rename on a case-insensitive volume resolves to the source itself.
      if (from.toLowerCase() === to.toLowerCase()) {
        const source = await lstat(from)
        if (source.dev === there.dev && source.ino === there.ino) return rename(from, to)
      }
      throw new HostError('conflict', t('files.alreadyExists', { path: display }))
    }
    await rename(from, to)
  })
}
