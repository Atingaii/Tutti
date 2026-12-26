import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { BOT_AVATAR_MAX_BYTES } from '@shared/bots'
import { BotStorage } from './storage'

describe('Bot avatar storage', () => {
  const bot = 'bot-abcdef'
  const png = Buffer.from('89504e470d0a1a0a', 'hex')
  let dir: string
  let store: BotStorage

  beforeEach(async () => {
    dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-avatar-'))
    store = new BotStorage(dir, () => {})
  })

  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  it.each([
    [png, 'png', 'image/png'],
    [Buffer.from('ffd8ffe0', 'hex'), 'jpg', 'image/jpeg'],
    [Buffer.from('RIFF0000WEBP'), 'webp', 'image/webp'],
  ] as const)('stores %o as %s even when the browser requests WebP', async (bytes, ext, mime) => {
    const data = bytes.toString('base64')
    const file = await store.saveAvatar(bot, 'image/webp', data)
    expect(file).toBe(`avatar.${ext}`)
    expect(await store.readAvatarDataUrl(bot, file)).toBe(`data:${mime};base64,${data}`)
  })

  it('rejects unsupported, truncated and oversized images before replacing a saved avatar', async () => {
    const file = await store.saveAvatar(bot, 'image/png', png.toString('base64'))
    for (const bytes of [
      Buffer.from('GIF89a'),
      Buffer.from('<svg/>'),
      Buffer.from('RIFF0000WAVE'),
      png.subarray(0, 7),
      Buffer.concat([png, Buffer.alloc(BOT_AVATAR_MAX_BYTES)]),
    ]) {
      await expect(store.saveAvatar(bot, 'image/png', bytes.toString('base64'))).rejects.toThrow()
    }
    expect(await readFile(path.join(store.botDir(bot), file))).toEqual(png)
  })

  it('leaves legacy mislabeled avatars readable without rewriting them', async () => {
    const file = 'avatar.webp'
    const folder = store.botDir(bot)
    await mkdir(folder, { recursive: true })
    await writeFile(path.join(folder, file), png)
    expect(await store.readAvatarDataUrl(bot, file)).toBe(
      `data:image/webp;base64,${png.toString('base64')}`,
    )
    expect(await readFile(path.join(folder, file))).toEqual(png)
  })
})
