import { mkdtemp, mkdir, readFile, rm, symlink, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { HostFsService } from './host-fs'

const tempDirs: string[] = []

afterEach(async () => {
  for (const dir of tempDirs.splice(0).reverse()) {
    await rm(dir, { recursive: true, force: true })
  }
})

async function createHarness() {
  const home = await mkdtemp(path.join(os.tmpdir(), 'tutti-host-fs-'))
  tempDirs.push(home)
  await mkdir(path.join(home, 'Downloads'), { recursive: true })
  await mkdir(path.join(home, 'Documents'), { recursive: true })

  const trashed: string[][] = []
  const service = new HostFsService({
    platform: process.platform,
    homeDir: () => home,
    media: vi.fn(async () => null),
    describeMedia: vi.fn(async () => null),
    trash: async (paths) => {
      trashed.push(paths)
      for (const target of paths) {
        await rm(target, { recursive: true, force: true })
      }
    },
  })

  return { home, service, trashed }
}

describe('HostFsService (fs.*)', () => {
  it('returns existing roots and lists directories with hidden toggle and symlink info', async () => {
    const { home, service } = await createHarness()
    const roots = await service.roots()
    expect(roots.home).toBe(home)
    expect(roots.roots.map((r) => r.kind)).toContain('home')
    expect(roots.roots.map((r) => r.kind)).toContain('downloads')
    expect(roots.roots.map((r) => r.kind)).toContain('documents')

    await writeFile(path.join(home, 'notes.txt'), 'hello world', 'utf8')
    await writeFile(path.join(home, '.secret'), 'hidden', 'utf8')
    await symlink(path.join(home, 'notes.txt'), path.join(home, 'link.txt'))
    await symlink(path.join(home, 'missing.txt'), path.join(home, 'broken.txt'))

    const visible = await service.listDir({ path: '~' })
    expect(visible.path).toBe(home)
    expect(visible.entries.map((e) => e.name)).not.toContain('.secret')
    expect(visible.entries.find((e) => e.name === 'link.txt')).toMatchObject({
      kind: 'symlink',
      targetKind: 'file',
    })
    expect(visible.entries.find((e) => e.name === 'broken.txt')).toMatchObject({
      kind: 'symlink',
      targetKind: 'broken',
    })

    const withHidden = await service.listDir({ path: home, includeHidden: true })
    expect(withHidden.entries.map((e) => e.name)).toContain('.secret')
  })

  it('refuses to replace existing files and dangling links on rename', async () => {
    const { home, service } = await createHarness()
    const source = path.join(home, 'source')
    const target = path.join(home, 'target')
    await writeFile(source, 'keep')
    await writeFile(target, 'existing')
    await expect(service.rename(source, target)).rejects.toMatchObject({ code: 'conflict' })
    expect(await readFile(target, 'utf8')).toBe('existing')
    if (process.platform !== 'win32') {
      await rm(target)
      await symlink('missing', target)
      await expect(service.rename(source, target)).rejects.toMatchObject({ code: 'conflict' })
    }
    expect(await readFile(source, 'utf8')).toBe('keep')
  })

  it('does not recreate a deleted file on a version-checked write', async () => {
    const { home, service } = await createHarness()
    const file = path.join(home, 'deleted')
    const initial = await service.write(file, 'before', null)
    await rm(file)
    await expect(service.write(file, 'after', initial.version)).rejects.toMatchObject({
      code: 'conflict',
    })
    await expect(readFile(file)).rejects.toMatchObject({ code: 'ENOENT' })
  })

  it('supports stat, read, version-checked write, mkdir, rename and delete', async () => {
    const { home, service, trashed } = await createHarness()
    const subDir = path.join(home, 'work', 'nested')
    await service.mkdir(subDir)

    const filePath = path.join(subDir, 'config.json')
    const written = await service.write(filePath, '{"ok":true}\n', null)
    expect(written.size).toBe(12)

    const st = await service.stat(filePath)
    expect(st.kind).toBe('file')
    expect(st.isText).toBe(true)

    const readRes = await service.read(filePath)
    expect(readRes).toMatchObject({
      kind: 'text',
      text: '{"ok":true}\n',
      editable: true,
      version: written.version,
    })

    await expect(service.write(filePath, 'stale', 'wrong-hash')).rejects.toMatchObject({
      code: 'conflict',
    })

    const updated = await service.write(filePath, '{"ok":false}\n', written.version)
    expect(updated.version).not.toBe(written.version)

    const renamedPath = path.join(subDir, 'config.bak.json')
    await service.rename(filePath, renamedPath)
    expect(await readFile(renamedPath, 'utf8')).toBe('{"ok":false}\n')

    // Binary probe
    const binPath = path.join(subDir, 'data.bin')
    await writeFile(binPath, Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x00, 0x01]))
    expect(await service.read(binPath)).toMatchObject({ kind: 'binary', size: 6 })
    expect((await service.stat(binPath)).isText).toBe(false)

    // Delete via trash and permanently
    await service.delete([renamedPath], false)
    expect(trashed).toEqual([[renamedPath]])

    await service.delete([binPath], true)
    await expect(service.stat(binPath)).rejects.toMatchObject({ code: 'not_found' })
  })

  it('rejects relative paths and NUL bytes', async () => {
    const { service } = await createHarness()
    await expect(service.listDir({ path: 'relative/path' })).rejects.toMatchObject({
      code: 'invalid_params',
    })
    await expect(service.stat('/tmp/bad\0path')).rejects.toMatchObject({
      code: 'invalid_params',
    })
  })
  it('preserves UTF-8 BOM across read and version-checked write while leaving BOM-less files without one', async () => {
    const { home, service } = await createHarness()
    const utf8Bom = Buffer.from([0xef, 0xbb, 0xbf])

    // File with UTF-8 BOM and non-ASCII text keeps its leading EF BB BF after edit and save.
    const withBomPath = path.join(home, 'with-bom.txt')
    await writeFile(withBomPath, Buffer.concat([utf8Bom, Buffer.from('before 汉字', 'utf8')]))

    const readBom = await service.read(withBomPath, true)
    expect(readBom.kind).toBe('text')
    if (readBom.kind !== 'text') return
    expect(readBom.editable).toBe(true)
    expect(readBom.text).toBe('\uFEFFbefore 汉字')

    const editedBom = readBom.text.replace('before', 'after')
    const writtenBom = await service.write(withBomPath, editedBom, readBom.version)
    const savedBomBytes = await readFile(withBomPath)
    expect(savedBomBytes.subarray(0, 3).equals(utf8Bom)).toBe(true)
    expect(savedBomBytes.subarray(3).toString('utf8')).toBe('after 汉字')
    expect(writtenBom.size).toBe(savedBomBytes.length)

    // Invalid UTF-8 following a BOM stays read-only and still preserves the leading BOM character.
    const invalidBomPath = path.join(home, 'invalid-bom.txt')
    await writeFile(invalidBomPath, Buffer.concat([utf8Bom, Buffer.from([0xff, 0x61])]))
    const readInvalidBom = await service.read(invalidBomPath, true)
    expect(readInvalidBom.kind).toBe('text')
    if (readInvalidBom.kind !== 'text') return
    expect(readInvalidBom.editable).toBe(false)
    expect(readInvalidBom.text.charCodeAt(0)).toBe(0xfeff)

    // File without UTF-8 BOM stays BOM-less across edit and save.
    const plainPath = path.join(home, 'plain.txt')
    await writeFile(plainPath, Buffer.from('before 汉字', 'utf8'))

    const readPlain = await service.read(plainPath, true)
    expect(readPlain.kind).toBe('text')
    if (readPlain.kind !== 'text') return
    expect(readPlain.editable).toBe(true)
    expect(readPlain.text).toBe('before 汉字')

    await service.write(plainPath, readPlain.text.replace('before', 'after'), readPlain.version)
    const savedPlainBytes = await readFile(plainPath)
    expect(savedPlainBytes.subarray(0, 3).equals(utf8Bom)).toBe(false)
    expect(savedPlainBytes.toString('utf8')).toBe('after 汉字')
  })
})
