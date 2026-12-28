import { mkdtemp, mkdir, rm, writeFile, readFile, symlink } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import { expect, it } from 'vitest'
import { RolesService } from './service'

it('updates only the chosen role dependencies and rejects stale revisions and symlinks', async () => {
  const userDataPath = await mkdtemp(path.join(os.tmpdir(), 'tutti-role-'))
  try {
    const roles = new RolesService({
      userDataPath,
      plugins: async () => [],
      kept: () => ({ mcp: [{ id: 'db', name: 'db', on: true }], skills: [] }),
      log: () => {},
    })
    await mkdir(roles.userDir, { recursive: true })
    const file = path.join(roles.userDir, 'check.md')
    await writeFile(file, '---\nname: Review # keep\n---\nCheck carefully.\n')
    const role = (await roles.listDetailed())[0]!
    const needs = { mcp: ['db'], skills: [] }
    await roles.updateTools(role.name, role.version!, needs)
    expect((await roles.resolve('check')).needs).toEqual(needs)
    expect(await readFile(file, 'utf8')).toContain('# keep')
    await expect(roles.updateTools(role.name, role.version!, needs)).rejects.toThrow()
    if (process.platform !== 'win32') {
      await symlink(file, path.join(roles.userDir, 'alias.md'))
      const alias = (await roles.listDetailed()).find((r) => r.name === 'alias')
      if (alias)
        await expect(roles.updateTools(alias.name, alias.version!, needs)).rejects.toThrow()
    }
  } finally {
    await rm(userDataPath, { recursive: true, force: true })
  }
})

it('edits user roles without replacing unrelated files or erasing tool metadata', async () => {
  const userDataPath = await mkdtemp(path.join(os.tmpdir(), 'tutti-edit-role-'))
  const roles = new RolesService({
    userDataPath,
    plugins: async () => [],
    kept: () => ({ mcp: [], skills: [] }),
    log: () => {},
  })
  const draft = {
    slug: 'review',
    title: 'Review',
    description: 'Check',
    body: 'Inspect the work.',
    suggests: { agent: 'codex' },
    needs: { mcp: [], skills: [] },
  }
  try {
    await roles.save(draft)
    const file = path.join(roles.userDir, 'review.md')
    await expect(roles.save(draft)).rejects.toThrow()
    const first = await roles.read('review')
    expect(first).toMatchObject(draft)
    expect(first.version).toMatch(/^[a-f0-9]{64}$/)
    const [summary] = await roles.list()
    expect(summary).toMatchObject({ ref: 'review', version: first.version })
    expect(summary).not.toHaveProperty('body')
    expect(summary).not.toHaveProperty('file')
    const source =
      '---\nname: Review # keep\ntracking: extra\nskills: [existing]\n---\nOld instructions\n'
    await writeFile(file, source)
    await expect(roles.save(first)).rejects.toThrow()
    await expect(roles.delete('review', first.version!)).rejects.toThrow()
    const current = await roles.read('review')
    expect(current.version).not.toBe(summary?.version)
    await roles.save({ ...current, title: 'Review again', body: 'Check again.' })
    const saved = await roles.read('review')
    expect(saved.needs.skills).toEqual(['existing'])
    expect(saved.body).toBe('Check again.')
    expect(await readFile(file, 'utf8')).toContain('tracking: extra')
    await expect(
      roles.save({ ...saved, needs: { skills: ['not-installed'], mcp: [] } }),
    ).rejects.toThrow()
    await roles.delete('review', saved.version!)
    expect(await roles.list()).toEqual([])
    await expect(roles.save({ ...draft, slug: '../outside' })).rejects.toThrow()
    await expect(roles.save({ ...draft, body: 'a'.repeat(32 * 1024) })).rejects.toThrow()
    if (process.platform !== 'win32') {
      const target = path.join(userDataPath, 'outside.md')
      await writeFile(target, source)
      await symlink(target, file)
      await expect(roles.read('review')).rejects.toThrow()
      await expect(roles.save(draft)).rejects.toThrow()
      await expect(roles.delete('review', current.version!)).rejects.toThrow()
      expect(await readFile(target, 'utf8')).toBe(source)
    }
  } finally {
    await rm(userDataPath, { recursive: true, force: true })
  }
})
