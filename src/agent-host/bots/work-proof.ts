import { createHash } from 'node:crypto'
import { constants, type Stats } from 'node:fs'
import { lstat, open, opendir, realpath } from 'node:fs/promises'
import path from 'node:path'
import { isDeepStrictEqual, stripVTControlCharacters } from 'node:util'
import { ARTIFACT_ENTRY } from '@shared/artifact-files'
import {
  BOT_RESULT_PREVIEW_LIMIT,
  botMaterialKey,
  type BotMaterial,
  type BotMaterialReference,
  type BotResultBatch,
} from '@shared/bot-delivery'
import type { BotEvidence, BotProof } from '@shared/bot-review'
import type { BotSessionRef } from '@shared/bots'
import { redactLogText } from '@shared/log/process-log'
import { TOOL_OUTPUT_LIMIT, type ThreadEntry, type ToolEntry } from '@shared/thread'
import type { ArtifactStore } from '../artifacts/store'
import { createExec } from '../git/exec'
import { canonicalizePath, isAbsolutePath, isInside, pathKey, samePath } from '../paths'
import type { SessionManager } from '../sessions'
import { PAGE_LIMIT } from '../threads/model'
import type { BotDeliveryReport } from './delivery'

type Query = Pick<BotProof, 'sessionId' | 'requestId' | 'project' | 'hostId'> & {
  botId: string
  since: number
}

const MAX_FILES = 8192
const MAX_BYTES = 64 * 1024 * 1024
const MAX_DOCUMENT = 256 * 1024
const MAX_RESULT_BYTES = 4 * 1024 * 1024
const MAX_RESULT_ARTIFACT_FILES = 128
type CapturePreview = (bytes: Buffer, truncated: boolean, fingerprint: string) => void
const { platform } = process

function owns(bot: BotSessionRef | null | undefined, query: Query, callerId: string | null) {
  return (
    bot?.role === 'work' &&
    bot.botId === query.botId &&
    bot.requestId === query.requestId &&
    bot.sourceKind === 'main' &&
    (bot.homeHostId ?? null) === callerId
  )
}

function target(sessions: SessionManager, query: Query, callerId: string | null) {
  const { sessionId, hostId, project } = query
  if (hostId !== null || callerId === '' || !owns(sessions.botRefOf(sessionId), query, callerId))
    return null
  const session = sessions.summary(sessionId)
  const tree = session.worktree
  const root = sessions.sessionFolder(sessionId)
  if (
    session.id !== sessionId ||
    !owns(session.bot, query, callerId) ||
    session.origin !== 'bot_work' ||
    session.archivedAt != null ||
    session.missing ||
    session.stillRunning ||
    session.workPending ||
    session.interrupted ||
    session.agentWorktree ||
    session.lastTurn?.reason !== 'end_turn' ||
    !Number.isSafeInteger(session.lastTurn.endedAt) ||
    session.lastTurn.endedAt > Date.now() ||
    (session.status !== 'ready' && session.status !== 'closed') ||
    !root ||
    !path.isAbsolute(root) ||
    !path.isAbsolute(project) ||
    !samePath(session.projectPath, project, platform) ||
    (tree &&
      (tree.state !== 'ready' || !tree.branch || tree.repositories?.length || tree.kept?.length)) ||
    !samePath(root, tree?.path ?? session.projectPath, platform)
  )
    return null
  return {
    root,
    agentId: session.agentId,
    status: session.status,
    branch: tree?.branch,
    updated: session.updatedAt,
    ended: session.lastTurn.endedAt,
  }
}

function digest(value: string | Buffer): string {
  return createHash('sha256').update(value).digest('hex')
}

function resultSession(sessions: SessionManager, sessionId: string, callerId: string | null) {
  const ref = sessions.botRefOf(sessionId)
  if (
    !ref?.requestId ||
    ref.sourceKind !== 'main' ||
    ref.role !== 'work' ||
    (ref.homeHostId ?? null) !== callerId
  )
    return null
  const session = sessions.summary(sessionId)
  if (
    session.id !== sessionId ||
    session.origin !== 'bot_work' ||
    session.missing ||
    !isDeepStrictEqual(ref, session.bot) ||
    session.agentWorktree ||
    (session.worktree && (session.worktree.repositories?.length || session.worktree.kept?.length))
  )
    return null
  const root = sessions.sessionFolder(sessionId)
  if (!root || !path.isAbsolute(root)) return null
  return {
    requestId: ref.requestId,
    project: session.projectPath,
    root,
    worktree: session.worktree?.branch ?? undefined,
  }
}

async function resultFile(
  root: string,
  material: Extract<BotMaterialReference, { kind: 'file' }>,
  preview?: CapturePreview,
): Promise<BotMaterial> {
  const file = path.join(root, material.path)
  try {
    if (!isInside(file, root, platform) || !samePath(await canonical(root), root, platform))
      return { ...material, state: 'unverified' }
    const stat = await statIfPresent(file)
    if (!stat) return { ...material, state: 'missing' }
    if (!stat.isFile() || !samePath(await canonical(file), file, platform))
      return { ...material, state: 'unverified' }
    if (stat.size > MAX_RESULT_BYTES) return { ...material, state: 'too_large' }
    const handle = await open(
      file,
      constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK,
    )
    try {
      const before = stamp(stat)
      if (stamp(await handle.stat()) !== before) return { ...material, state: 'changed' }
      const hash = createHash('sha256')
      const buffer = Buffer.allocUnsafe(Math.min(64 * 1024, stat.size))
      const sample = preview ? Buffer.alloc(Math.min(stat.size, BOT_RESULT_PREVIEW_LIMIT)) : null
      for (let left = stat.size; left > 0;) {
        const { bytesRead } = await handle.read(buffer, 0, Math.min(left, buffer.length), null)
        if (!bytesRead) return { ...material, state: 'changed' }
        hash.update(buffer.subarray(0, bytesRead))
        const offset = stat.size - left
        if (sample && offset < sample.length)
          buffer.copy(sample, offset, 0, Math.min(bytesRead, sample.length - offset))
        left -= bytesRead
      }
      const after = await statIfPresent(file)
      if (!after || stamp(after) !== before || !samePath(await canonical(file), file, platform))
        return { ...material, state: 'changed' }
      const fingerprint = hash.digest('hex')
      if (sample) preview?.(sample, stat.size > sample.length, fingerprint)
      return { ...material, state: 'available', fingerprint }
    } finally {
      await handle.close()
    }
  } catch (cause) {
    return {
      ...material,
      state: (cause as NodeJS.ErrnoException).code === 'ENOENT' ? 'missing' : 'unreadable',
    }
  }
}

async function resultMaterial(
  store: Pick<ArtifactStore, 'get' | 'content'>,
  source: Pick<BotResultBatch, 'sessionId' | 'project' | 'root'>,
  ref: BotMaterialReference,
  preview?: CapturePreview,
): Promise<BotMaterial> {
  if (ref.kind === 'file')
    return resultFile(
      source.root,
      ref,
      /\.(?:md|mdx|rst|adoc|txt|csv|json|html?|log)$/i.test(ref.path) ? preview : undefined,
    )
  try {
    const found = await store.get(ref.id, { project: source.project, version: ref.version })
    if (found.artifact.deletedAt !== null) return { ...ref, state: 'missing' }
    if (
      found.version.version !== ref.version ||
      found.version.author !== source.sessionId ||
      !samePath(found.artifact.project, source.project, platform)
    )
      return { ...ref, state: 'unverified' }
    if (found.files.length > MAX_RESULT_ARTIFACT_FILES) return { ...ref, state: 'too_large' }
    const content = await store.content(ref.id, ref.version)
    if (
      content.version !== ref.version ||
      !content.files.length ||
      content.files.length !== found.files.length
    )
      return { ...ref, state: 'unverified' }
    for (const file of content.files) {
      const stat = await statIfPresent(file.file)
      if (!stat) return { ...ref, state: 'missing' }
      if (!stat.isFile() || stat.size !== file.size) return { ...ref, state: 'unreadable' }
    }
    if (preview && !found.type) {
      const entry = content.files.find((file) => file.path === ARTIFACT_ENTRY)
      const expected = found.files.find((file) => file.path === ARTIFACT_ENTRY)?.hash
      if (entry && expected && entry.size <= MAX_RESULT_BYTES) {
        const captured = await resultFile(
          path.dirname(entry.file),
          {
            kind: 'file',
            role: ref.role,
            path: path.basename(entry.file),
          },
          (bytes, truncated, fingerprint) => {
            if (fingerprint === expected) preview(bytes, truncated, content.key)
          },
        )
        if (captured.state !== 'available' || captured.fingerprint !== expected)
          return { ...ref, state: captured.state === 'available' ? 'changed' : captured.state }
      }
    }
    const title = found.artifact.title.replace(/\s+/g, ' ').trim().slice(0, 200)
    return { ...ref, state: 'available', fingerprint: content.key, ...(title ? { title } : {}) }
  } catch (cause) {
    const code = (cause as { code?: unknown }).code
    return { ...ref, state: code === 'not_found' || code === 'deleted' ? 'missing' : 'unreadable' }
  }
}

export async function recordBotResult(
  sessions: SessionManager,
  store: Pick<ArtifactStore, 'get' | 'content'>,
  sessionId: string,
  callerId: string | null,
  report: BotDeliveryReport,
  revision: number,
  reportedAt: number,
): Promise<BotResultBatch | null> {
  const source = resultSession(sessions, sessionId, callerId)
  if (!source || !report.materials?.length) return null
  const batch = { ...source, sessionId, revision, reportedAt, checks: report.checks }
  const materials = await Promise.all(
    report.materials.map((ref) => resultMaterial(store, batch, ref)),
  )
  return isDeepStrictEqual(source, resultSession(sessions, sessionId, callerId))
    ? { ...batch, materials }
    : null
}

export async function recheckBotResult(
  sessions: SessionManager,
  store: Pick<ArtifactStore, 'get' | 'content'>,
  batch: BotResultBatch,
  callerId: string | null,
  materialKey?: string,
): Promise<BotResultBatch> {
  const { requestId, project, root, worktree, sessionId } = batch
  const source = resultSession(sessions, sessionId, callerId)
  const matches =
    source && source.requestId === requestId && samePath(source.project, project, platform)
  let preview: BotResultBatch['preview']
  const materials = matches
    ? await Promise.all(
        batch.materials.map(async (previous): Promise<BotMaterial> => {
          if (
            previous.kind === 'file' &&
            (!samePath(source.root, root, platform) || source.worktree !== worktree)
          )
            return { ...previous, state: 'missing' }
          const current = await resultMaterial(
            store,
            batch,
            previous,
            materialKey && materialKey === botMaterialKey(previous)
              ? (bytes, truncated, fingerprint) => {
                  if (previous.fingerprint !== fingerprint || bytes.includes(0)) return
                  try {
                    const text = redactLogText(
                      new TextDecoder('utf-8', { fatal: true }).decode(bytes, {
                        stream: truncated,
                      }),
                    )
                    preview = {
                      key: materialKey,
                      text: text.slice(0, BOT_RESULT_PREVIEW_LIMIT),
                      truncated: truncated || text.length > BOT_RESULT_PREVIEW_LIMIT,
                    }
                  } catch {
                    return
                  }
                }
              : undefined,
          )
          if (current.state !== 'available') return { ...previous, state: current.state }
          if (!previous.fingerprint) return { ...previous, state: 'unverified' }
          return {
            ...previous,
            state: current.fingerprint === previous.fingerprint ? 'available' : 'changed',
          }
        }),
      )
    : null
  if (materials && isDeepStrictEqual(source, resultSession(sessions, sessionId, callerId)))
    return { ...batch, materials, ...(preview ? { preview } : {}) }
  return {
    ...batch,
    materials: batch.materials.map((material) => ({ ...material, state: 'unverified' })),
  }
}

async function canonical(file: string): Promise<string> {
  return canonicalizePath(file, platform, realpath)
}

async function statIfPresent(file: string) {
  try {
    return await lstat(file)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null
    throw error
  }
}

function stamp(stat: Stats): string {
  return [stat.dev, stat.ino, stat.mode, stat.size, stat.mtimeMs, stat.ctimeMs].join(':')
}

// Reading file names from the index avoids running repository-defined clean filters.
async function git(cwd: string, args: string[]): Promise<string> {
  const { exec } = createExec(() => process.env)
  const result = await exec(
    'git',
    ['-c', 'core.fsmonitor=false', '-c', 'core.untrackedCache=false', ...args],
    {
      cwd,
      timeoutMs: 4000,
      maxBuffer: 2 * 1024 * 1024,
      env: { GIT_NO_LAZY_FETCH: '1', GIT_ALLOW_PROTOCOL: '' },
    },
  )
  if (result.code !== 0 || result.stdout.includes('\ufffd'))
    throw new Error('Unreadable repository')
  return result.stdout
}

async function gitRoot(root: string) {
  const output = await git(root, [
    'rev-parse',
    '--path-format=absolute',
    '--show-toplevel',
    '--git-common-dir',
    '--absolute-git-dir',
    'HEAD^{commit}',
  ])
  const [top, common, dir, head, ...rest] = output.trimEnd().split(/\r?\n/)
  if (
    rest.length ||
    !/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(head) ||
    !samePath(await canonical(top), root, platform)
  )
    throw new Error('Unverified Git root')
  return { common: await canonical(common), dir: await canonical(dir), head }
}

// A later command can recreate mount points. Keep the names private and never
// accept a different list of files as a timestamp-only change to the root.
async function commandDirectory(root: string, folder: Stats, since?: number) {
  const entries: string[] = []
  const deadline = Date.now() + 1500
  let count = 0
  for await (const entry of await opendir(root)) {
    if (++count > MAX_FILES || entry.name.includes('\ufffd') || Date.now() > deadline) return
    if (entry.isDirectory() && since !== undefined) {
      const child = path.join(root, entry.name)
      const before = await lstat(child)
      if (!before.isDirectory()) return
      // Only an empty mount created during this turn may disappear.
      if (before.birthtimeMs >= since) {
        const dir = await opendir(child)
        try {
          if (!(await dir.read())) {
            if (stamp(await lstat(child)) !== stamp(before)) return
            continue
          }
        } finally {
          await dir.close()
        }
      }
    }
    entries.push((entry.isDirectory() ? 'd' : entry.isFile() ? 'f' : 'x') + entry.name)
  }
  if (stamp(await lstat(root)) !== stamp(folder)) return
  return digest(JSON.stringify([folder.dev, folder.ino, folder.mode, entries.sort()]))
}

export interface BotTurnRoot {
  root: string
  directory: string
  observedAt: number
}

export async function observeBotTurnRoot(root: string): Promise<BotTurnRoot | undefined> {
  if (!path.isAbsolute(root)) return
  const folder = await lstat(root)
  if (!folder.isDirectory() || !samePath(root, await canonical(root), platform)) return
  const directory = await commandDirectory(root, folder)
  if (directory) return { root, directory, observedAt: Date.now() }
}

export async function recordBotCommandRoot(
  root: string,
  tool: ToolEntry,
  since?: number,
  initial?: BotTurnRoot,
) {
  const facts = tool.execution
  const input = directCommand(tool)
  if (
    !input ||
    !/^(?:node +--test|(?:pnpm +(?:exec +)?|npx +)?vitest +run|(?:python3? +-m +)?pytest) /.test(
      input,
    ) ||
    !facts?.startedAt ||
    facts.conflict ||
    facts.directory ||
    !samePath(root, facts.cwd, platform) ||
    !path.isAbsolute(root) ||
    (tool.status !== 'in_progress' && tool.status !== 'completed' && tool.status !== 'failed')
  )
    return
  const folder = await lstat(root)
  if (!folder.isDirectory() || !samePath(root, await canonical(root), platform)) return
  if (Math.max(folder.mtimeMs, folder.ctimeMs) <= facts.startedAt) {
    const directory = await commandDirectory(root, folder, since).catch(() => undefined)
    if (directory) return directory
  }
  // The provider can report the start after its temporary mounts are already gone.
  // The turn snapshot must still agree with the rechecked directory and all file stamps.
  if (initial?.root === root && initial.observedAt < facts.startedAt) return initial.directory
}

async function workspace(
  root: string,
  project: string,
  branch: string | undefined,
  documents: Set<string>,
  earliestObserved: number,
) {
  const files = new Map<string, string>()
  const paths = new Set<string>()
  const metadata = new Map<string, string | null>()
  const hash = createHash('sha256')
  let latestEntry = 0
  let bytes = 0
  const deadline = Date.now() + 10000
  function record(file: string, stat: Stats | null) {
    if (Date.now() > deadline || metadata.size >= MAX_FILES) throw new Error('Snapshot limit')
    metadata.set(file, stat ? stamp(stat) : null)
    if (stat && file !== root) latestEntry = Math.max(latestEntry, stat.mtimeMs, stat.ctimeMs)
  }
  async function inspect(file: string) {
    if (metadata.has(file)) return
    const stat = await statIfPresent(file)
    record(file, stat)
    const name = path.relative(root, file).split(path.sep).join('/')
    if (!stat) {
      hash.update(JSON.stringify([name, null]))
      return
    }
    bytes += stat.size
    if (!stat.isFile() || bytes > MAX_BYTES || !samePath(await canonical(file), file, platform)) {
      throw new Error('Unsupported workspace file')
    }
    const handle = await open(
      file,
      constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK,
    )
    try {
      if (stamp(await handle.stat()) !== stamp(stat)) throw new Error('File replaced')
      const buffer = Buffer.allocUnsafe(Math.min(64 * 1024, stat.size))
      const key = pathKey(file, platform)
      paths.add(key)
      const text = documents.has(key) && stat.size <= MAX_DOCUMENT ? ([] as Buffer[]) : null
      hash.update(JSON.stringify([name, stat.mode & 0o111, stat.size]))
      for (let left = stat.size; left > 0;) {
        const { bytesRead } = await handle.read(buffer, 0, Math.min(left, buffer.length), null)
        if (!bytesRead) throw new Error('Short file')
        const chunk = buffer.subarray(0, bytesRead)
        hash.update(chunk)
        text?.push(Buffer.from(chunk))
        left -= bytesRead
      }
      if (text)
        files.set(key, new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(text)))
    } finally {
      await handle.close()
    }
  }

  const folder = await lstat(root)
  if (!folder.isDirectory() || !samePath(root, await canonical(root), platform)) return null
  record(root, folder)
  const latestRoot = Math.max(folder.mtimeMs, folder.ctimeMs)
  const directory = latestRoot > earliestObserved ? await commandDirectory(root, folder) : undefined
  const dotGit = await statIfPresent(path.join(root, '.git'))
  let prefix = 'snapshot'
  if (dotGit) {
    if (!dotGit.isDirectory() && !dotGit.isFile()) return null
    if (dotGit.isFile()) record(path.join(root, '.git'), dotGit)
    const repo = await gitRoot(root)
    const ref = (await git(root, ['symbolic-ref', 'HEAD'])).trimEnd()
    if (
      !ref.startsWith('refs/heads/') ||
      !isInside(path.resolve(repo.common, ref), repo.common, platform)
    )
      return null
    if (branch) {
      if (
        ref !== 'refs/heads/' + branch ||
        samePath(root, project, platform) ||
        !samePath(repo.common, (await gitRoot(project)).common, platform)
      )
        return null
      const trees = await git(project, [
        '-c',
        'core.quotepath=false',
        'worktree',
        'list',
        '--porcelain',
      ])
      const registered = trees.split(/\r?\n\r?\n/).some((item) => {
        const [folder, head, branch, ...flags] = item.split(/\r?\n/)
        return (
          folder.startsWith('worktree ') &&
          samePath(folder.slice(9), root, platform) &&
          head === 'HEAD ' + repo.head &&
          branch === 'branch ' + ref &&
          !flags.some((flag) => flag.startsWith('prunable'))
        )
      })
      if (!registered) return null
    }
    const headPath = path.join(repo.dir, 'HEAD')
    record(headPath, await lstat(headPath))
    const refPath = path.join(repo.common, ref)
    const loose = await statIfPresent(refPath)
    record(refPath, loose)
    if (!loose) {
      const packed = path.join(repo.common, 'packed-refs')
      record(packed, await lstat(packed))
    }
    prefix = 'git:' + repo.head
    const list = () => git(root, ['ls-files', '--cached', '--others', '--exclude-standard', '-z'])
    const inventory = await list()
    hash.update(inventory)
    const names = inventory.split('\0')
    if (names.length > MAX_FILES || names.pop() !== '') return null
    for (const name of names) {
      if (
        !name ||
        name.includes('\t') ||
        name.includes('\\') ||
        name.split('/').some((part) => !part || part === '.' || part === '..')
      )
        return null
      const file = path.resolve(root, name)
      if (!isInside(file, root, platform)) return null
      for (let dir = path.dirname(file); !metadata.has(dir); dir = path.dirname(dir)) {
        const stat = await statIfPresent(dir)
        if (stat && !stat.isDirectory()) return null
        record(dir, stat)
      }
      await inspect(file)
    }
    if (inventory !== (await list()) || !isDeepStrictEqual(await gitRoot(root), repo)) return null
  } else {
    if (branch) return null
    const dirs = [root]
    const names: string[] = []
    for (const dir of dirs) {
      for await (const entry of await opendir(dir)) {
        if (
          entry.name === '.git' ||
          entry.name.includes('\ufffd') ||
          dirs.length + names.length >= MAX_FILES
        )
          return null
        const file = path.join(dir, entry.name)
        if (entry.isDirectory()) {
          const stat = await lstat(file)
          if (!stat.isDirectory()) return null
          record(file, stat)
          dirs.push(file)
        } else if (entry.isFile()) names.push(file)
        else return null
      }
    }
    for (const file of names.sort()) await inspect(file)
  }
  for (const [file, before] of metadata) {
    const now = await statIfPresent(file)
    if (Date.now() > deadline || before !== (now ? stamp(now) : null)) return null
  }
  const latest = Math.max(latestEntry, latestRoot)
  return {
    version: prefix + ':' + hash.digest('hex'),
    latest,
    latestEntry,
    directory,
    files,
    paths,
  }
}

function outputOf(tool: ToolEntry): string | null {
  const read = tool.execution?.numberedRead
  if (read !== undefined) {
    return tool.toolKind === 'read' &&
      !tool.content.length &&
      tool.execution?.startedAt !== undefined &&
      tool.execution.exitCode === 0 &&
      /^[0-9a-f]{64}$/.test(read)
      ? read
      : null
  }
  const item = tool.content[0]
  if (
    tool.content.length !== 1 ||
    item?.type !== 'markdown' ||
    item.markdown.length > TOOL_OUTPUT_LIMIT
  )
    return null
  const body = item.markdown.replace(/\r\n/g, '\n')
  const fence = /^(`{3,})(?:console)?\n/.exec(body)
  if (fence && body.endsWith('\n' + fence[1]))
    return body.slice(fence[0].length, -fence[1].length - 1)
  return tool.toolKind === 'read' ? body : null
}

function vitestCount(line: string, failed: boolean): number | null {
  const result = /^(?:([1-9]\d*) failed(?: \| )?)?(?:([1-9]\d*) passed)? \((\d+)\)$/.exec(
    line.trim(),
  )
  if (!result || !!result[1] !== failed) return null
  const count = Number(result[1] ?? 0) + Number(result[2] ?? 0)
  return count && count === Number(result[3]) ? count : null
}

function targetName(root: string, file: string) {
  const name = path.relative(root, file).split(path.sep).join('/')
  if (
    !/^[\p{L}\p{N}._/-]{1,240}$/u.test(name) ||
    /(?:^|\/)\.|(?:password|secret|token|api[_-]?key|credential)[_.-]/i.test(name) ||
    redactLogText(name) !== name
  )
    return 'file-' + digest(name).slice(0, 12)
  return name
}

function directCommand(tool: ToolEntry) {
  const input = tool.rawInput?.trim()
  return tool.toolKind === 'execute' &&
    input &&
    input.length <= 512 &&
    tool.title.trim() === input &&
    !tool.locations.length
    ? input
    : null
}

function literalPath(name: string) {
  return (
    /^(?:[A-Za-z]:[\\/])?[\w./-][\w./\\-]*$/.test(name) &&
    !name.includes('..') &&
    (platform === 'win32' || !name.includes('\\'))
  )
}

function command(tool: ToolEntry, output: string, root: string, files: Set<string>) {
  const input = directCommand(tool)
  if (!input) return null
  const args = input.split(/ +/)
  const name = args.findLast((arg) => !arg.startsWith('-'))
  if (!name || !literalPath(name)) return null
  const file = path.resolve(root, name)
  if (!isInside(file, root, platform) || !files.has(pathKey(file, platform))) return null
  const absolute = path.isAbsolute(name)
  const text = stripVTControlCharacters(output).trim()
  const roots = [...text.matchAll(/^[ \t]*(RUN[ \t]+v[\w.-]+|rootdir:)[ \t]+(.+)$/gm)]
  if (
    roots.length > 1 ||
    (roots.length && !samePath(roots[0][2].trim(), root, platform)) ||
    /\b(?:skip|skipped|pending|todo|ignored|filtered out|deselected|cancelled|interrupted|aborted|xfailed|xpassed)\b/i.test(
      text.replace(/^[#ℹ] (?:skipped|todo|cancelled) 0$/gm, ''),
    )
  )
    return null
  const failed = tool.status === 'failed'
  let runner: string
  let count: number
  const index = args.lastIndexOf(name)
  args.splice(index, 1)
  const cmd = args.join(' ')
  if (
    /^(?:pnpm (?:exec )?|npx )?vitest run(?: (?:--maxWorkers=[1-9]\d*|--reporter=verbose))*$/.test(
      cmd,
    )
  ) {
    if (!/\.(?:spec|test)\.[cm]?[jt]sx?$/.test(name) || !roots[0]?.[1].startsWith('RUN'))
      return null
    const summary =
      /^[ \t]*Test Files[ \t]+(.+)\n[ \t]*Tests[ \t]+(.+)\n[ \t]*Start at[ \t]+\d\d:\d\d:\d\d\n[ \t]*Duration[ \t]+[\d.]+m?s(?: \([^\n]*\))?$/m.exec(
        text,
      )
    if (
      !summary ||
      !text.endsWith(summary[0]) ||
      !text.startsWith('RUN ') ||
      text.match(/^[ \t]*(?:Test Files|Tests)[ \t]+/gm)?.length !== 2 ||
      vitestCount(summary[1], failed) !== 1
    )
      return null
    const rows = [
      ...text.matchAll(
        /^[ \t]*(✓|❯|FAIL)[ \t]+(?:\|[^|\n]+\|[ \t]+)?(\S+\.[cm]?[jt]sx?)[ \t]+(?:\(|>|$)/gm,
      ),
    ]
    for (const [, state, reported] of rows) {
      if ((!failed && state === 'FAIL') || !samePath(path.resolve(root, reported), file, platform))
        return null
    }
    // Vitest filters by case-insensitive substring, and its default reporter can omit file rows.
    if (!rows.length) {
      if (cmd.includes('--reporter=verbose')) return null
      const key = pathKey(file, platform)
      const filter = path.relative(root, file).toLowerCase()
      for (const other of files) {
        if (other !== key && other.toLowerCase().includes(filter)) return null
      }
    }
    count = vitestCount(summary[2], failed) ?? 0
    runner = 'Vitest'
  } else if (/^node --test(?: --(?:experimental-)?test-isolation=none)?$/.test(cmd)) {
    if (index !== args.length || !absolute || roots.length || !/\.[cm]?[jt]s$/.test(name))
      return null
    const rows = [
      ...text.matchAll(
        /^([#ℹ]) tests (\d+)\n\1 suites \d+\n\1 pass (\d+)\n\1 fail (\d+)\n\1 cancelled 0\n\1 skipped 0\n\1 todo 0\n\1 duration_ms [\d.]+$/gm,
      ),
    ]
    if (rows.length !== 1 || (!failed && !text.endsWith(rows[0][0]))) return null
    const [, format, total, passes, failures] = rows[0]
    const records =
      format === '#' ? /^(not )?ok \d+ - (.+)$/gm : /^[ \t]*([✔✖]) (.+) \([\d.]+ms\)$/gm
    const results = [...text.slice(0, rows[0].index).matchAll(records)]
    count = Number(total)
    if (
      Boolean(Number(failures)) !== failed ||
      count !== Number(passes) + Number(failures) ||
      results.length !== count ||
      results.filter((row) => row[1] === 'not ' || row[1] === '✖').length !== Number(failures)
    )
      return null
    // Node also reports a single file as a passing test when it saw no registered cases.
    const title = results[0]?.[2]
    if (!failed && count === 1 && title && samePath(path.resolve(root, title), file, platform))
      return null
    runner = 'Node'
  } else if (/^(?:python3? -m )?pytest(?: -q)?$/.test(cmd)) {
    if (!name.endsWith('.py') || (roots[0] ? roots[0][1] !== 'rootdir:' : !absolute)) return null
    const summaries = [
      ...text.matchAll(
        /^(?:=+ )?(?:([1-9]\d*) failed(?:, )?)?(?:([1-9]\d*) passed)? in \d+(?:\.\d+)?s(?: =+)?$/gm,
      ),
    ]
    const rows = [...text.matchAll(/^(?:(\S+\.py)[ \t]+)?([.F]+)[ \t]+\[100%\]$/gm)]
    if (
      summaries.length !== 1 ||
      !text.endsWith(summaries[0][0]) ||
      rows.length !== 1 ||
      (rows[0][1] ? !samePath(path.resolve(root, rows[0][1]), file, platform) : !absolute)
    )
      return null
    const [, failures, passes] = summaries[0]
    count = Number(failures ?? 0) + Number(passes ?? 0)
    if (
      !!failures !== failed ||
      rows[0][2].length !== count ||
      (rows[0][2].match(/F/g)?.length ?? 0) !== Number(failures ?? 0)
    )
      return null
    runner = 'pytest'
  } else return null
  return Number.isSafeInteger(count) && count > 0
    ? `${runner} ${targetName(root, file)} (${count} ${count === 1 ? 'test' : 'tests'})`
    : null
}

function documentPath(root: string, tool: ToolEntry): string | null {
  let file: string
  if (tool.toolKind === 'read' && tool.locations.length === 1) {
    file = tool.locations[0].path
  } else {
    const printed = /^(?:nl -ba|cat -n) (.+)$/.exec(directCommand(tool) ?? '')
    if (!printed || !literalPath(printed[1])) return null
    file = printed[1]
  }
  if (
    !/\.(?:md|mdx|markdown|rst|adoc|txt)$/i.test(file) ||
    file.split(/[\\/]/).includes('..') ||
    !isInside(file, root, platform)
  )
    return null
  return pathKey(file, platform)
}

function documentLabel(
  tool: ToolEntry,
  output: string,
  root: string,
  file: string,
  content?: string,
): string | null {
  if (!content || tool.status !== 'completed') return null
  const lines = content.replace(/\r\n/g, '\n').replace(/\n$/, '').split('\n')
  if (tool.execution?.numberedRead !== undefined) {
    if (!lines.some((line) => line.trim())) return null
    const rows = lines.map((line, i) => i + 1 + '\t' + line).join('\n')
    if (rows.length > TOOL_OUTPUT_LIMIT || digest(rows) !== output) return null
    return `Document ${targetName(root, file)} lines 1-${lines.length}`
  }
  const seen = output.split('\n')
  let start = tool.locations[0]?.line ?? 1
  let separator = '\t'
  if (tool.toolKind === 'execute') {
    if (seen.length !== lines.length) return null
  } else if (tool.locations[0].line === undefined) {
    const header = /^Read file (.+), lines ([1-9]\d*)-([1-9]\d*)$/.exec(seen.shift()!)
    if (!header || !samePath(header[1], file, platform)) return null
    start = Number(header[2])
    if (start + seen.length - 1 !== Number(header[3])) return null
    separator = ': '
  }
  const end = start + seen.length - 1
  if (
    !Number.isSafeInteger(start) ||
    start < 1 ||
    end > lines.length ||
    !lines.slice(start - 1, end).some((line) => line.trim())
  )
    return null
  for (const [i, row] of seen.entries()) {
    const text = tool.toolKind === 'execute' ? row.replace(/^ +/, '') : row
    if (text !== start + i + separator + lines[start + i - 1]) return null
  }
  return `Document ${targetName(root, file)} lines ${start}-${end}`
}

function checkedAt(tool: ToolEntry, root: string, earliest: number, ended: number) {
  const execution = tool.execution
  if (execution === undefined) return earliest
  if (!execution || execution.conflict) return null
  const { cwd, startedAt, exitCode } = execution
  if (
    typeof cwd !== 'string' ||
    !isAbsolutePath(cwd, platform) ||
    cwd.split(/[\\/]/).includes('..') ||
    !samePath(cwd, root, platform) ||
    (exitCode !== undefined &&
      (!Number.isSafeInteger(exitCode) || (exitCode === 0) !== (tool.status === 'completed'))) ||
    (startedAt !== undefined &&
      (!Number.isSafeInteger(startedAt) || startedAt < earliest || startedAt > ended))
  )
    return null
  return startedAt ?? earliest
}

function checks(
  entries: ThreadEntry[],
  query: Query,
  callerId: string | null,
  ended: number,
  root: string,
) {
  const tools: { tool: ToolEntry; promptId: string; at: number; output: string }[] = []
  const turn: typeof tools = []
  let promptId = ''
  let sent: string | undefined
  let followUp: string | undefined
  let at: number | undefined
  let truncated = false
  for (const entry of entries) {
    if (entry.kind === 'user') {
      turn.length = 0
      promptId = entry.id
      followUp = undefined
      sent = undefined
      at =
        !entry.steered &&
        !entry.shown &&
        !entry.channel &&
        !entry.approval &&
        !entry.kettu &&
        entry.from?.bot?.id === query.botId &&
        (entry.from.hostId === undefined || entry.from.hostId === callerId) &&
        (entry.device?.id ?? null) === callerId &&
        !entry.from.event &&
        !entry.from.ended &&
        !entry.from.handoff &&
        entry.at !== undefined &&
        Number.isSafeInteger(entry.at) &&
        entry.at >= query.since &&
        entry.at <= ended
          ? entry.at
          : undefined
      const text =
        entry.content.length === 1 && entry.content[0]?.type === 'text' ? entry.content[0].text : ''
      if (at !== undefined && text.startsWith('Tutti review ' + query.requestId + ' revision '))
        sent = digest(text)
    } else if (entry.kind === 'turn_end' || entry.kind === 'takeover') {
      if (entry.kind === 'turn_end' && entry.stopReason === 'end_turn') {
        tools.push(...turn)
        if (at !== undefined && sent) followUp = sent
      }
      sent = undefined
      turn.length = 0
      at = undefined
    } else if (at !== undefined && entry.kind === 'agent') {
      // Older entries and replayed calls can lack a start. Keep the preceding host time as a lower bound.
      if (entry.at !== undefined)
        at =
          Number.isSafeInteger(entry.at) && entry.at >= at && entry.at <= ended
            ? entry.at
            : undefined
    } else if (at !== undefined && entry.kind === 'tool') {
      const permission = entry.permissionResult
      if (
        (entry.toolKind !== 'execute' && entry.toolKind !== 'read') ||
        (entry.status !== 'completed' && entry.status !== 'failed') ||
        entry.undone ||
        entry.permission ||
        (permission && (typeof permission === 'string' || permission.kind.startsWith('reject'))) ||
        entry.id.length > 256 ||
        !/^[\w.:/-]+(?:#\d+)?$/.test(entry.id)
      )
        continue
      const started = checkedAt(entry, root, at, ended)
      if (started === null) continue
      const output = outputOf(entry)
      if (output) turn.push({ tool: entry, promptId, at: started, output })
      else if (
        entry.content.some(
          (item) => item.type === 'markdown' && item.markdown.length > TOOL_OUTPUT_LIMIT,
        )
      )
        truncated = true
    }
  }
  return { candidates: tools.slice(-64), followUp, truncated: truncated || tools.length > 64 }
}

export async function readBotProof(
  sessions: SessionManager,
  query: Query,
  callerId: string | null = null,
): Promise<BotProof | null> {
  try {
    if (!Number.isSafeInteger(query.since) || query.since < 0) return null
    const source = target(sessions, query, callerId)
    if (!source) return null
    const { project, sessionId, requestId, hostId } = query
    const snapshot = await sessions.snapshot(sessionId)
    if (
      snapshot.session.id !== sessionId ||
      snapshot.session.origin !== 'bot_work' ||
      !owns(snapshot.session.bot, query, callerId) ||
      !samePath(snapshot.session.projectPath, project, platform) ||
      snapshot.session.agentId !== source.agentId ||
      snapshot.session.status !== source.status ||
      snapshot.session.queue.length ||
      snapshot.session.pendingInterSession?.length ||
      snapshot.entries.length > PAGE_LIMIT
    )
      return null
    const { candidates, followUp, truncated } = checks(
      snapshot.entries,
      query,
      callerId,
      source.ended,
      source.root,
    )
    const documents = new Set<string>()
    let earliestObserved = Infinity
    for (const { tool, at } of candidates) {
      if (tool.execution?.directory) earliestObserved = Math.min(earliestObserved, at)
      const file = documentPath(source.root, tool)
      if (file) documents.add(file)
    }
    const tree = await workspace(
      source.root,
      await canonical(project),
      source.branch,
      documents,
      earliestObserved,
    )
    if (!tree || !isDeepStrictEqual(source, target(sessions, query, callerId))) return null
    const { version } = tree
    const missingStart =
      snapshot.older != null &&
      !snapshot.entries.some(
        (entry) => entry.kind === 'user' && entry.at !== undefined && entry.at <= query.since,
      )
    const evidence: BotEvidence[] = []
    for (const { tool, promptId, at, output } of candidates) {
      const file = documentPath(source.root, tool)
      if (tree.latest > at) {
        if (tree.latest > source.ended || tree.latestEntry > at) continue
        const observed = tool.execution?.directory
        if (file ? !tool.execution?.numberedRead : !observed || observed !== tree.directory)
          continue
      }
      const label = file
        ? documentLabel(tool, output, source.root, file, tree.files.get(file))
        : tool.toolKind === 'execute'
          ? command(tool, output, source.root, tree.paths)
          : null
      if (!label) continue
      const outcome = tool.status === 'completed' ? 'passed' : 'failed'
      const id = digest(
        JSON.stringify([
          sessionId,
          requestId,
          query.botId,
          callerId,
          hostId,
          project,
          query.since,
          version,
          source.root,
          source.agentId,
          promptId,
          tool.id,
          ...(tool.execution
            ? [tool.execution.cwd, tool.execution.startedAt, tool.execution.exitCode]
            : []),
          at,
          outcome,
          file ?? tool.rawInput,
          output,
        ]),
      )
      evidence.push({
        id,
        entryId: tool.id,
        method: file ? 'document' : 'command',
        outcome,
        label,
        version,
        at,
      })
    }
    return {
      sessionId,
      requestId,
      project,
      hostId,
      version,
      evidence,
      ...(truncated || missingStart ? { coverage: 'truncated' as const } : {}),
      ...(followUp ? { followUp } : {}),
    }
  } catch {
    return null
  }
}
