import { expect, it } from 'vitest'
import path from 'node:path'
import { mkdir, writeFile, readFile } from 'node:fs/promises'
import { tempFolder } from '../testing/temp'
import { primaryServers, primarySkills, profileSkillDirs } from './profile-tools'

it('reads only portable MCP declarations and honors isolated and disabled entries', async () => {
  const root = await tempFolder('tutti-primary-')
  const file = path.join(root, 'config.toml')
  const content =
    'model = "other"\n[mcp_servers.db]\ncommand = "db"\n[mcp_servers.clash]\ncommand = "never"\n[mcp_servers.secret]\ncommand = "never"\nenv = {OPENAI_API_KEY="private"}\n[mcp_servers.restricted]\ncommand = "never"\nenabled_tools = ["safe"]\n[mcp_servers.off]\ncommand="never"\nenabled=false\n'
  await writeFile(file, content)
  const run = () => primaryServers('codex~test', [{ path: file, layout: 'codex' }], ['clash'])
  const result = await run()
  expect(result.map((s) => s.name)).toEqual(['db'])
  expect(JSON.stringify(result)).not.toContain('private')
  expect(await readFile(file, 'utf8')).toBe(content)
  await writeFile(file, '[mcp_servers.next]\ncommand="next"')
  expect((await run()).map((s) => s.name)).toEqual(['next'])
})
it('reads real primary skill directories only and preserves local overrides', async () => {
  const root = await tempFolder('tutti-primary-')
  const own = path.join(root, 'own')
  for (const name of ['allowed', 'mine', '.system']) {
    await mkdir(path.join(root, 'skills', name), { recursive: true })
    await writeFile(path.join(root, 'skills', name, 'SKILL.md'), '---\nname: sample\n---')
  }
  await mkdir(path.join(own, 'skills', 'mine'), { recursive: true })
  expect(await primarySkills(root, own)).toEqual([
    ['allowed', path.join(root, 'skills', 'allowed')],
  ])
  expect(await primarySkills(root, root)).toEqual([])
})

it('discovers isolated skills under each harness layout without using the credential directory as a skill root', async () => {
  const home = await tempFolder('tutti-profile-')
  const own = path.join(home, 'added')
  expect(profileSkillDirs('antigravity', home, null, own)).toEqual([
    path.join(home, '.gemini'),
    path.join(own, '.gemini'),
  ])
  expect(profileSkillDirs('zcode', home, path.join(home, '.zcode'), own)).toEqual([
    path.join(home, '.zcode'),
    path.join(own, '.zcode'),
  ])
  expect(profileSkillDirs('deepseek', home, path.join(home, 'custom'), own)).toEqual([
    path.join(home, 'custom'),
    own,
  ])
})
