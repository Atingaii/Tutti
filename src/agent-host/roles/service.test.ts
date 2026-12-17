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
