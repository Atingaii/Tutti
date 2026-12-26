// Host-side storage for installed Bot avatar packs under `<userDataPath>/avatar-packs/<id>/`.
// Every pack passes Tier 1 static validation (avatars.json format 1, <= 5 MiB / 150 files,
// square PNG/WebP or sanitized SVG) before anything is written to disk.

import { createHash, randomUUID } from 'node:crypto'
import { constants, type Stats } from 'node:fs'
import { lstat, mkdir, open, readdir, readFile, rm, writeFile } from 'node:fs/promises'
import path from 'node:path'
import {
  AVATAR_PACK_MANIFEST,
  AVATAR_PACK_MAX_BYTES,
  AVATAR_PACK_MAX_FILES,
  AVATAR_PACK_MAX_IMAGE_BYTES,
  validateAvatarAssetBytes,
  AVATAR_PACK_STATES,
  normalizeAvatarAssetPath,
  validateAvatarPackFiles,
  type AvatarPackAvatar,
  type AvatarPackFileEntry,
  type AvatarPackImageMime,
  type AvatarPackProblem,
  type AvatarPackSource,
  type AvatarPackState,
  type InstalledAvatarPack,
} from '@shared/avatar-packs'
import { collectAvatarRigAssets, type AvatarRig } from '@shared/avatar-rig'
import { readBytes } from '../files'
import { recoverFolders, removeFolder, replaceFolder } from '../replace-folder'
import { packAvatarFileName } from './avatar-transfer'

const SOURCE_META_FILE = '.kettu-source.json'
const STAGING_PREFIX = '.staging-'
const OS_JUNK = new Set(['.ds_store', 'thumbs.db'])
const MAX_FOLDER_DEPTH = 8
const PACK_ID_SAFE = /^[a-z0-9](?:[a-z0-9-]{0,46}[a-z0-9])?$/

const MIME_BY_EXT: Record<string, AvatarPackImageMime> = {
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
}

interface StoredSourceMeta {
  source: AvatarPackSource
  installedAt: number
}

export type AvatarPackInstallOutcome =
  { ok: true; pack: InstalledAvatarPack } | { ok: false; problems: AvatarPackProblem[] }

interface PackAvatarImage {
  mime: AvatarPackImageMime
  bytes: Uint8Array
}

export interface ReadPackAvatarResult {
  packId: string
  avatar: AvatarPackAvatar
  files: Partial<Record<AvatarPackState, PackAvatarImage>> & {
    motion?: { rig: AvatarRig; assets: ReadonlyMap<string, PackAvatarImage> }
  }
}

async function isFolder(dir: string): Promise<boolean> {
  return (await lstat(dir).catch(() => null))?.isDirectory() === true
}

async function readSnapshotFile(file: string, before: Stats): Promise<Uint8Array> {
  const handle = await open(
    file,
    constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0),
  )
  try {
    const current = await handle.stat()
    if (
      !current.isFile() ||
      current.dev !== before.dev ||
      current.ino !== before.ino ||
      current.size !== before.size ||
      current.mtimeMs !== before.mtimeMs
    ) {
      throw new Error('An avatar pack file changed while it was being read.')
    }
    const bytes = await readBytes(handle, before.size + 1)
    if (bytes.length !== before.size || (await handle.stat()).mtimeMs !== before.mtimeMs) {
      throw new Error('An avatar pack file changed while it was being read.')
    }
    return bytes
  } finally {
    await handle.close()
  }
}

async function readFolderFiles(rootDir: string): Promise<AvatarPackFileEntry[]> {
  const out: AvatarPackFileEntry[] = []
  let totalBytes = 0

  const walk = async (absDir: string, relPrefix: string, depth: number): Promise<void> => {
    if (depth > MAX_FOLDER_DEPTH) throw new Error('Avatar pack folder nesting is too deep.')
    const entries = await readdir(absDir)
    for (const name of entries) {
      if (name === '.git' || name === SOURCE_META_FILE || OS_JUNK.has(name.toLowerCase())) continue
      const abs = path.join(absDir, name)
      const st = await lstat(abs)
      if (st.isSymbolicLink()) {
        throw new Error(`Symbolic links are not allowed in avatar packs (${name}).`)
      }
      const rel = relPrefix ? `${relPrefix}/${name}` : name
      if (st.isDirectory()) {
        await walk(abs, rel, depth + 1)
      } else if (st.isFile()) {
        if (out.length >= AVATAR_PACK_MAX_FILES) {
          throw new Error(`Avatar pack exceeds the ${AVATAR_PACK_MAX_FILES} file limit.`)
        }
        if (totalBytes + st.size > AVATAR_PACK_MAX_BYTES) {
          throw new Error(
            `Avatar pack exceeds the ${AVATAR_PACK_MAX_BYTES / (1024 * 1024)} MiB limit.`,
          )
        }
        const bytes = await readSnapshotFile(abs, st)
        totalBytes += bytes.byteLength
        out.push({ path: rel, bytes })
      }
    }
  }

  const before = await lstat(rootDir)
  if (!before.isDirectory()) throw new Error('Expected an avatar pack directory.')
  await walk(rootDir, '', 0)
  const after = await lstat(rootDir)
  if (after.dev !== before.dev || after.ino !== before.ino) {
    throw new Error('The avatar pack changed while it was being read.')
  }
  return out
}

function toDataUrl(mime: AvatarPackImageMime, bytes: Uint8Array): string {
  return `data:${mime};base64,${Buffer.from(bytes).toString('base64')}`
}

/** Manages installed Bot avatar packs on the host data directory. */
export class AvatarPackStore {
  readonly rootDir: string

  constructor(userDataPath: string) {
    this.rootDir = path.join(userDataPath, 'avatar-packs')
  }

  packDir(packId: string): string {
    if (!PACK_ID_SAFE.test(packId)) throw new Error(`Invalid avatar pack id: ${packId}`)
    return path.join(this.rootDir, packId)
  }

  /** Lists all valid installed avatar packs along with preloaded `idle` preview data URLs. */
  async list(): Promise<InstalledAvatarPack[]> {
    let entries: string[]
    try {
      const root = await lstat(this.rootDir)
      if (!root.isDirectory()) return []
      await recoverFolders(this.rootDir, (name) => PACK_ID_SAFE.test(name))
      entries = await readdir(this.rootDir)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return []
      throw error
    }
    const packs: InstalledAvatarPack[] = []
    for (const entry of entries) {
      if (entry.startsWith(STAGING_PREFIX) || !PACK_ID_SAFE.test(entry)) continue
      const dir = path.join(this.rootDir, entry)
      const st = await lstat(dir).catch(() => null)
      if (!st?.isDirectory()) continue
      const pack = await this.readInstalledPack(entry, dir).catch(() => null)
      if (pack) packs.push(pack)
    }
    return packs.sort((a, b) => b.installedAt - a.installedAt || a.name.localeCompare(b.name))
  }

  /** Installs or updates an avatar pack from a local folder after full static validation. */
  async installFromFolder(folderPath: string): Promise<AvatarPackInstallOutcome> {
    let files: AvatarPackFileEntry[]
    try {
      files = await readFolderFiles(folderPath)
    } catch (error) {
      return {
        ok: false,
        problems: [{ path: AVATAR_PACK_MANIFEST, message: (error as Error).message }],
      }
    }
    return this.installFromFiles(files, { kind: 'local', path: folderPath })
  }

  /**
   * Validates and atomically writes an avatar pack from in-memory file entries (used by
   * Marketplace downloads, GitHub snapshots, and local installs).
   */
  async installFromFiles(
    files: readonly AvatarPackFileEntry[],
    source: AvatarPackSource,
    options: { expectedVersion?: string; expectedSha256ByPath?: Record<string, string> } = {},
  ): Promise<AvatarPackInstallOutcome> {
    if (options.expectedSha256ByPath) {
      const hashProblems: AvatarPackProblem[] = []
      for (const file of files) {
        const expected = options.expectedSha256ByPath[file.path]
        if (!expected) continue
        const actual = createHash('sha256').update(file.bytes).digest('hex')
        if (actual !== expected) {
          hashProblems.push({ path: file.path, message: 'Downloaded file checksum mismatch.' })
        }
      }
      if (hashProblems.length > 0) return { ok: false, problems: hashProblems }
    }

    const validated = validateAvatarPackFiles(files, {
      expectedVersion: options.expectedVersion,
    })
    if (!validated.ok) return { ok: false, problems: validated.problems }

    const packId = validated.manifest.id
    const targetDir = this.packDir(packId)
    await mkdir(this.rootDir, { recursive: true })
    if (!(await isFolder(this.rootDir)))
      throw new Error('The avatar pack directory is unavailable.')
    await recoverFolders(this.rootDir, (name) => PACK_ID_SAFE.test(name))
    const stagingDir = path.join(this.rootDir, `${STAGING_PREFIX}${packId}-${randomUUID()}`)
    const now = Date.now()

    try {
      await mkdir(stagingDir, { recursive: true })
      for (const file of files) {
        const clean = file.path.replace(/\\/g, '/')
        const abs = path.join(stagingDir, clean)
        await mkdir(path.dirname(abs), { recursive: true })
        await writeFile(abs, file.bytes)
      }
      const meta: StoredSourceMeta = { source, installedAt: now }
      await writeFile(path.join(stagingDir, SOURCE_META_FILE), `${JSON.stringify(meta, null, 2)}\n`)
      await replaceFolder(stagingDir, targetDir)
    } catch (error) {
      await rm(stagingDir, { recursive: true, force: true }).catch(() => {})
      throw error
    }

    const previews: Record<string, string> = {}
    const fileMap = new Map(files.map((f) => [f.path.replace(/\\/g, '/'), f.bytes]))
    for (const av of validated.manifest.avatars) {
      const idleBytes = fileMap.get(av.states.idle)
      const mime = validated.mimeByPath[av.states.idle]
      if (idleBytes && mime) previews[av.id] = toDataUrl(mime, idleBytes)
    }

    return {
      ok: true,
      pack: {
        id: packId,
        name: validated.manifest.name,
        description: validated.manifest.description,
        ...(validated.manifest.locales ? { locales: validated.manifest.locales } : {}),
        version: validated.manifest.version,
        ...(validated.manifest.license ? { license: validated.manifest.license } : {}),
        source,
        avatars: validated.manifest.avatars,
        states: validated.states,
        modes: validated.modes,
        installedAt: now,
        previews,
      },
    }
  }

  /** Removes an installed pack directory without touching any Bot's copied avatar files. */
  async remove(packId: string): Promise<void> {
    const dir = this.packDir(packId)
    if (await isFolder(this.rootDir)) await removeFolder(dir)
  }

  /** A proposal refers to content, even if the pack was replaced under the same id. */
  async readProposedImage(packId: string, avatarId: string, file: string): Promise<string | null> {
    const loaded = await this.readAvatarStateFiles(packId, avatarId)
    const idle = loaded?.files.idle
    if (!idle || packAvatarFileName('idle', idle.mime, idle.bytes) !== file) return null
    return toDataUrl(idle.mime, idle.bytes)
  }

  /** Reads a single image asset from an installed pack as a data URL. */
  async readAssetDataUrl(packId: string, relPath: string): Promise<string | null> {
    const norm = normalizeAvatarAssetPath(relPath)
    if (!norm) return null
    const ext = path.extname(norm).toLowerCase()
    const mime = MIME_BY_EXT[ext]
    if (!mime) return null
    try {
      if (!(await isFolder(this.rootDir))) return null
      let base = this.packDir(packId)
      if (!(await isFolder(base))) return null
      const parts = norm.split('/')
      for (const part of parts.slice(0, -1)) {
        base = path.join(base, part)
        if (!(await isFolder(base))) return null
      }
      const file = path.join(base, parts[parts.length - 1]!)
      const stat = await lstat(file)
      if (!stat.isFile() || stat.size > AVATAR_PACK_MAX_IMAGE_BYTES) return null
      const bytes = await readSnapshotFile(file, stat)
      if (!validateAvatarAssetBytes(bytes, mime).ok) return null
      return toDataUrl(mime, bytes)
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return null
      throw error
    }
  }

  /** Reads a character's images and motion from one validated snapshot. */
  async readAvatarStateFiles(
    packId: string,
    avatarId: string,
  ): Promise<ReadPackAvatarResult | null> {
    const dir = this.packDir(packId)
    if (!(await isFolder(this.rootDir))) return null
    const entries = await readFolderFiles(dir).catch(() => null)
    if (!entries) return null
    const pack = validateAvatarPackFiles(entries)
    if (!pack.ok || pack.manifest.id !== packId) return null
    const avatar = pack.manifest.avatars.find((a) => a.id === avatarId)
    if (!avatar) return null
    // Copy the exact bytes that passed validation, even during a concurrent update.
    const snapshot = new Map(entries.map((f) => [f.path, f.bytes]))
    const files: ReadPackAvatarResult['files'] = {}
    for (const state of AVATAR_PACK_STATES) {
      const rel = avatar.states[state]
      if (!rel) continue
      const bytes = snapshot.get(rel)
      const mime = pack.mimeByPath[rel]
      if (!bytes || !mime) return null
      files[state] = { mime, bytes }
    }
    if (!files.idle) return null
    if (avatar.rig) {
      const assets = new Map<string, PackAvatarImage>()
      for (const rel of collectAvatarRigAssets(avatar.rig)) {
        const bytes = snapshot.get(rel)
        const mime = pack.mimeByPath[rel]
        if (!bytes || !mime) return null
        assets.set(rel, { mime, bytes })
      }
      files.motion = { rig: avatar.rig, assets }
    }
    return { packId, avatar, files }
  }

  private async readInstalledPack(
    packId: string,
    dir: string,
  ): Promise<InstalledAvatarPack | null> {
    const files = await readFolderFiles(dir)
    const validated = validateAvatarPackFiles(files)
    if (!validated.ok || validated.manifest.id !== packId) return null
    let meta: StoredSourceMeta = { source: { kind: 'local' }, installedAt: 0 }
    try {
      const marker = path.join(dir, SOURCE_META_FILE)
      const stat = await lstat(marker)
      if (!stat.isFile() || stat.size > AVATAR_PACK_MAX_IMAGE_BYTES) return null
      const raw = JSON.parse(await readFile(marker, 'utf8')) as Partial<StoredSourceMeta>
      if (raw && typeof raw === 'object' && raw.source) {
        meta = {
          source: raw.source,
          installedAt: typeof raw.installedAt === 'number' ? raw.installedAt : 0,
        }
      }
    } catch {
      // Missing source file defaults to local.
    }

    const fileMap = new Map(files.map((f) => [f.path.replace(/\\/g, '/'), f.bytes]))
    const previews: Record<string, string> = {}
    for (const av of validated.manifest.avatars) {
      const idleBytes = fileMap.get(av.states.idle)
      const mime = validated.mimeByPath[av.states.idle]
      if (idleBytes && mime) previews[av.id] = toDataUrl(mime, idleBytes)
    }

    return {
      id: packId,
      name: validated.manifest.name,
      description: validated.manifest.description,
      ...(validated.manifest.locales ? { locales: validated.manifest.locales } : {}),
      version: validated.manifest.version,
      ...(validated.manifest.license ? { license: validated.manifest.license } : {}),
      source: meta.source,
      avatars: validated.manifest.avatars,
      states: validated.states,
      modes: validated.modes,
      installedAt: meta.installedAt,
      previews,
    }
  }
}
