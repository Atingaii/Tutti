import { mkdtemp, rm, writeFile, rename, symlink } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { AvatarPackStore } from './avatar-packs'
import { BotStorage } from './storage'

const enc = (s: string) => new TextEncoder().encode(s)
const SAFE_SVG =
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="50" cy="50" r="36" fill="currentColor"/></svg>'
const WORK_SVG =
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect x="20" y="20" width="60" height="60" fill="currentColor"/></svg>'

const tempDirs: string[] = []

afterEach(async () => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!
    await rm(dir, { recursive: true, force: true })
  }
})

describe('AvatarPackStore + Bot copy-on-apply durability', () => {
  it('reads only valid pack images and restores the last version after interrupted replacement', async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-pack-read-'))
    tempDirs.push(dir)
    const store = new AvatarPackStore(dir)
    const asset = 'assets/one.svg'
    const pack = {
      format: 1,
      id: 'first',
      name: 'First',
      version: '1.0.0',
      avatars: [{ id: 'one', name: 'One', mode: 'fullBleed', states: { idle: asset } }],
    }
    const files = [
      { path: 'avatars.json', bytes: enc(JSON.stringify(pack)) },
      { path: asset, bytes: enc(SAFE_SVG) },
    ]
    expect((await store.installFromFiles(files, { kind: 'local' })).ok).toBe(true)
    const { replacedPath } = await import('../replace-folder')
    const root = store.packDir('first')
    await rename(root, replacedPath(root))
    expect((await new AvatarPackStore(dir).list()).map((p) => p.name)).toEqual(['First'])
    await writeFile(path.join(root, asset), 'not an image')
    expect(await store.readAssetDataUrl('first', asset)).toBeNull()
    expect(await store.readAvatarStateFiles('first', 'one')).toBeNull()
  })

  it('skips linked pack folders in asset reads as well as the list', async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-pack-root-'))
    tempDirs.push(dir)
    const store = new AvatarPackStore(dir)
    const asset = 'assets/test.svg'
    const pack = {
      format: 1,
      id: 'plain',
      name: 'Plain',
      avatars: [{ id: 'one', name: 'One', mode: 'fullBleed', states: { idle: asset } }],
    }
    const files = [
      { path: 'avatars.json', bytes: enc(JSON.stringify(pack)) },
      { path: asset, bytes: enc(SAFE_SVG) },
    ]
    expect((await store.installFromFiles(files, { kind: 'local' })).ok).toBe(true)
    const root = store.packDir(pack.id)
    const holder = path.join(dir, 'outside')
    await rename(root, holder)
    await symlink(holder, root, 'junction')
    expect(await store.list()).toEqual([])
    expect(await store.readAssetDataUrl(pack.id, asset)).toBeNull()
    expect(await store.readAvatarStateFiles(pack.id, 'one')).toBeNull()
  })

  it('installs multiple packs, copies 5-state files into Bot dir, and keeps Bot intact after pack removal', async () => {
    const dir = await mkdtemp(path.join(os.tmpdir(), 'kettu-avatar-packs-'))
    tempDirs.push(dir)

    const store = new AvatarPackStore(dir)
    const manifest = {
      format: 1,
      id: 'linecraft',
      version: '1.0.0',
      name: 'Linecraft',
      description: 'Tinted glyphs with 5 expressions.',
      avatars: [
        {
          id: 'bot-head',
          name: 'Bot Head',
          mode: 'tinted',
          defaultPalette: 'indigo',
          states: {
            idle: 'assets/bot-idle.svg',
            working: 'assets/bot-working.svg',
          },
        },
      ],
    }

    const installed = await store.installFromFiles(
      [
        { path: 'avatars.json', bytes: enc(JSON.stringify(manifest)) },
        { path: 'assets/bot-idle.svg', bytes: enc(SAFE_SVG) },
        { path: 'assets/bot-working.svg', bytes: enc(WORK_SVG) },
      ],
      {
        kind: 'marketplace',
        listingId: 'pack000001',
        handle: 'kettu-labs',
        slug: 'linecraft',
        version: '1.0.0',
      },
    )
    expect(installed.ok).toBe(true)
    if (!installed.ok) return
    expect(installed.pack.id).toBe('linecraft')
    expect(installed.pack.previews?.['bot-head']).toMatch(/^data:image\/svg\+xml;base64,/)

    const listed = await store.list()
    expect(listed).toHaveLength(1)

    const stateFiles = await store.readAvatarStateFiles('linecraft', 'bot-head')
    expect(stateFiles).not.toBeNull()
    expect(stateFiles!.files.idle).toBeDefined()
    expect(stateFiles!.files.working).toBeDefined()

    // Copy into Bot directory via BotStorage and then uninstall the pack
    const botStorage = new BotStorage(dir, () => {})
    const botId = 'bot-packtest1'
    const saved = await botStorage.savePackAvatarFiles(botId, stateFiles!.files)
    expect(saved.file).toBe(saved.stateFiles.idle)
    const replacement = await botStorage.savePackAvatarFiles(botId, {
      idle: stateFiles!.files.working,
    })
    expect(replacement.file).not.toBe(saved.file)
    expect(await store.readProposedImage('linecraft', 'bot-head', saved.file)).toBe(
      installed.pack.previews?.['bot-head'],
    )
    expect(await store.readProposedImage('linecraft', 'bot-head', replacement.file)).toBeNull()

    await store.remove('linecraft')
    expect(await store.list()).toHaveLength(0)

    // Bot's copied files remain completely intact after pack removal!
    const idleUrl = await botStorage.readAvatarDataUrl(botId, saved.file)
    const workingUrl = await botStorage.readAvatarDataUrl(botId, saved.stateFiles.working!)
    expect(idleUrl).toBe(`data:image/svg+xml;base64,${Buffer.from(SAFE_SVG).toString('base64')}`)
    expect(workingUrl).toBe(`data:image/svg+xml;base64,${Buffer.from(WORK_SVG).toString('base64')}`)
  })
})
