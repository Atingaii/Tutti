// Read the user's tool declarations for a session, never the account or project settings.
import { lstat, readdir } from 'node:fs/promises'
import path from 'node:path'
import type { AgentId, HarnessId } from '@shared/agents'
import type { MarketServer } from '@shared/marketplace'
import { importedServer, type McpConfigFile } from './mcp-config'
import { isBridgeSpec } from './mcp-terminal-files'
import { readMcpConfig } from './mcp-discovery'

export async function primaryServers(
  agentId: AgentId,
  files: McpConfigFile[],
  reserved: readonly string[],
): Promise<MarketServer[]> {
  const used = new Set(['kettu', 'tutti', ...reserved].map((name) => name.toLowerCase()))
  const entries: MarketServer[] = []
  for (const file of files) {
    const read = await readMcpConfig({ ...file, portableOnly: true, respectProjectDisabled: true })
    if (!read) continue
    for (const server of read.servers) {
      const { spec, name, source, secrets } = server
      if (
        source.project ||
        isBridgeSpec(spec) ||
        !/^[a-zA-Z0-9_-]{1,64}$/.test(name) ||
        used.has(name.toLowerCase()) ||
        Object.keys(secrets).length
      )
        continue
      if (spec.type === 'http') {
        if (spec.headers.length || /[?#]/.test(spec.url)) continue
      } else if (
        spec.env.length ||
        spec.args.some((arg) => /secret|password|api[-_]?key|token|authorization/i.test(arg))
      )
        continue
      used.add(name.toLowerCase())
      entries.push({
        ...importedServer('primary:' + agentId + ':' + name, server, name, [agentId], []),
        run: { mode: 'agent' },
      })
    }
    if (file.firstOf) break
  }
  return entries
}

export function profileSkillDirs(
  harness: HarnessId,
  home: string,
  main: string | null,
  own: string,
): [string, string] | null {
  switch (harness) {
    case 'antigravity':
      return [path.join(home, '.gemini'), path.join(own, '.gemini')]
    case 'zcode':
      return [main ?? path.join(home, '.zcode'), path.join(own, '.zcode')]
    case 'codex':
      return [main ?? path.join(home, '.codex'), own]
    case 'claude-code':
      return [main ?? path.join(home, '.claude'), own]
    case 'codebuddy':
      return [main ?? path.join(home, '.codebuddy'), own]
    case 'deepseek':
      return [main ?? path.join(home, '.dsh'), own]
    default:
      return null
  }
}

export async function primarySkills(root: string, own: string): Promise<[string, string][]> {
  if (path.resolve(root) === path.resolve(own)) return []
  const source = path.join(root, 'skills')
  if (!(await lstat(source).catch(() => null))?.isDirectory()) return []
  const local = new Set(
    (await readdir(path.join(own, 'skills')).catch(() => [])).map((entry) => entry.toLowerCase()),
  )
  const result: [string, string][] = []
  for (const entry of await readdir(source, { withFileTypes: true }).catch(() => [])) {
    if (
      !entry.isDirectory() ||
      !/^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(entry.name) ||
      local.has(entry.name.toLowerCase())
    )
      continue
    const dir = path.join(source, entry.name)
    if ((await lstat(path.join(dir, 'SKILL.md')).catch(() => null))?.isFile())
      result.push([entry.name, dir])
  }
  return result
}
