import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import JSZip from 'jszip'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { DEV_BROWSER_EXTENSION_ID, NATIVE_MESSAGING_HOST_NAME } from '@shared/browser-host'
import { BrowserExtensionUpdater, bundledExtensionUpdate } from './extension-updates'

let root: string
beforeEach(async () => {
  root = await mkdtemp(join(tmpdir(), 'tutti-extension-'))
})
afterEach(async () => {
  await rm(root, { recursive: true, force: true })
})

const icons = (size: string) => readFile(join('build', 'icons', size + 'x' + size + '.png'))

describe('Tutti offline extension updates', () => {
  it('limits updates to known, older unpacked profiles', () => {
    const older = {
      instanceId: 'profile-a',
      extensionId: DEV_BROWSER_EXTENSION_ID,
      extensionVersion: '0.0.1',
    }
    const bundled = bundledExtensionUpdate([older])
    expect(bundled?.outdatedInstanceIds).toEqual(['profile-a'])
    expect(
      bundledExtensionUpdate([
        { ...older, extensionVersion: bundled!.version },
        { ...older, extensionVersion: '999.100.3' },
        { ...older, extensionVersion: '0.1.0-preview' },
        { ...older, extensionId: 'unrelated' },
      ]),
    ).toMatchObject({ outdatedInstanceIds: [] })
  })

  it('returns a recoverable error when creating the directory fails and allows a retry', async () => {
    const location = join(root, 'Downloads')
    await writeFile(location, 'untouched')
    const updater = new BrowserExtensionUpdater(
      () => location,
      () => {},
      icons,
    )
    await expect(updater.save()).resolves.toBe('storage-error')
    expect(await readFile(location, 'utf8')).toBe('untouched')
    await rm(location)
    await expect(updater.save()).resolves.toBe('saved')
    expect(await readdir(location)).toHaveLength(1)
  })

  it('exports only trusted assets and never replaces a previous file', async () => {
    const revealed: string[] = []
    const updater = new BrowserExtensionUpdater(
      () => root,
      (file) => revealed.push(file),
      icons,
    )
    await expect(Promise.all([updater.save(), updater.save()])).resolves.toEqual(['saved', 'saved'])
    expect(revealed).toHaveLength(1)
    const archive = await JSZip.loadAsync(await readFile(revealed[0]!))
    expect(Object.keys(archive.files).sort()).toEqual([
      'icon128.png',
      'icon16.png',
      'icon32.png',
      'icon48.png',
      'manifest.json',
      'popup.css',
      'popup.html',
      'popup.js',
      'worker.js',
    ])
    expect(await archive.file('worker.js')!.async('string')).toContain(NATIVE_MESSAGING_HOST_NAME)
    expect(JSON.parse(await archive.file('manifest.json')!.async('string')).version).toBe(
      bundledExtensionUpdate([])?.version,
    )
    await writeFile(revealed[0]!, 'keep')
    await expect(updater.save()).resolves.toBe('saved')
    expect(await readFile(revealed[0]!, 'utf8')).toBe('keep')
    expect(revealed[1]).not.toBe(revealed[0])
  })

  it('does not leave a partial download if an asset is unreadable', async () => {
    const updater = new BrowserExtensionUpdater(
      () => root,
      () => {},
      async () => {
        throw new Error('unreadable')
      },
    )
    await expect(updater.save()).resolves.toBe('failed')
    expect(await readdir(root)).toEqual([])
  })
})
