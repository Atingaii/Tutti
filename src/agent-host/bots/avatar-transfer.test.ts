import { mkdir, mkdtemp, readdir, readFile, rm, symlink, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { AVATAR_PACK_MAX_IMAGE_BYTES, AVATAR_PACK_STATES } from '@shared/avatar-packs'
import type { BotAvatar } from '@shared/bots'
import { collectAvatarFiles, restoreMovedAvatar } from './avatar-transfer'
import { BotStorage } from './storage'

describe('Bot avatar files', () => {
  const id = 'bot-abcdef'
  const svg = Buffer.from('<svg width="160" height="160"><circle r="16"/></svg>')
  const pack: Extract<BotAvatar, { kind: 'pack' }> = {
    kind: 'pack',
    packId: 'example',
    avatarId: 'circle',
    mode: 'fullBleed',
    file: 'avatar-idle.svg',
    stateFiles: { idle: 'avatar-idle.svg', working: 'avatar-working.svg' },
  }
  let root: string
  let store: BotStorage
  let dir: string

  beforeEach(async () => {
    root = await mkdtemp(path.join(os.tmpdir(), 'tutti-bot-avatar-'))
    store = new BotStorage(root, () => {})
    dir = store.botDir(id)
    await mkdir(dir, { recursive: true })
  })

  afterEach(async () => {
    await rm(root, { recursive: true, force: true })
  })

  it('only reads regular avatar files and never follows a link', async () => {
    await writeFile(path.join(dir, 'other.svg'), svg)
    await symlink(path.join(dir, 'other.svg'), path.join(dir, 'avatar-idle.svg'))
    expect(await store.readAvatarDataUrl(id, 'other.svg')).toBeNull()
    expect(await store.readAvatarDataUrl(id, 'avatar-idle.svg')).toBeNull()
    expect(await readFile(path.join(dir, 'other.svg'))).toEqual(svg)
  })

  it('checks the format, dimensions and size of copied pack images', async () => {
    const file = 'avatar-working.png'
    const rectangle = Buffer.from('89504e470d0a1a0a0000000d494844520000008000000090', 'hex')
    for (const bytes of [svg, rectangle, Buffer.alloc(AVATAR_PACK_MAX_IMAGE_BYTES + 1)]) {
      await writeFile(path.join(dir, file), bytes)
      expect(await store.readAvatarDataUrl(id, file)).toBeNull()
    }
  })

  it('counts the primary image once and restores each state after serialization', async () => {
    const states = AVATAR_PACK_STATES.map((state) => {
      const bytes = Buffer.from(`<svg><text>${state}</text></svg>`)
      return [state, { bytes, mime: 'image/svg+xml' }] as const
    })
    const saved = await store.savePackAvatarFiles(id, Object.fromEntries(states))
    const avatar = { ...pack, ...saved }
    const budget = { left: states.reduce((sum, [, file]) => sum + file.bytes.length, 0) }
    const files = await collectAvatarFiles(dir, avatar, budget)
    expect(budget.left).toBe(0)
    const target = store.botDir('bot-fedcba')
    const bundle = JSON.parse(JSON.stringify({ avatar: files[0], avatarFiles: files }))
    expect(await restoreMovedAvatar(target, avatar, bundle)).toEqual(avatar)
    for (const [state, { bytes }] of states) {
      expect(await readFile(path.join(target, saved.stateFiles[state]!))).toEqual(bytes)
    }
  })

  it('drops missing state references from a legacy move and falls back when idle is absent', async () => {
    const avatar = { fileName: pack.file, data: svg.toString('base64') }
    expect(await restoreMovedAvatar(dir, pack, { avatar })).toEqual({
      ...pack,
      stateFiles: { idle: pack.file },
    })
    expect(await restoreMovedAvatar(dir, pack, { avatar: null })).toMatchObject({ kind: 'preset' })
  })

  it('rejects incomplete, unrelated and invalid files before writing any image', async () => {
    const avatar = { fileName: pack.file, data: svg.toString('base64') }
    const working = { ...avatar, fileName: 'avatar-working.svg' }
    for (const avatarFiles of [
      [avatar],
      [avatar, avatar],
      [avatar, { ...working, fileName: 'ROLE.md' }],
      [avatar, { ...working, data: 'invalid' }],
      [avatar, { ...working, data: Buffer.from('<svg><script/></svg>').toString('base64') }],
    ]) {
      await expect(restoreMovedAvatar(dir, pack, { avatar, avatarFiles })).rejects.toThrow()
      expect(await readdir(dir)).toEqual([])
    }
  })
})
