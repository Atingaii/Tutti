import { createHash } from 'node:crypto'
import { constants } from 'node:fs'
import { lstat, mkdir, open, rm } from 'node:fs/promises'
import path from 'node:path'
import {
  AVATAR_PACK_MAX_IMAGE_BYTES,
  AVATAR_PACK_STATES,
  validateAvatarAssetBytes,
  type AvatarPackImageMime,
  type AvatarPackState,
} from '@shared/avatar-packs'
import {
  AVATAR_RIG_MAX_STORED_BYTES,
  collectAvatarRigAssets,
  isAvatarRigAsset,
  isAvatarRigFile,
  parseStoredAvatarRig,
} from '@shared/avatar-rig'
import { sniffBotAvatarMime } from '@shared/bot-avatar-image'
import {
  BOT_AVATAR_MAX_BYTES,
  type BotAvatar,
  type BotAvatarMimeType,
  type BotMoveAvatarFile,
  type BotMoveBundle,
} from '@shared/bots'
import { HostError, invalidParams } from '../errors'
import { readBytes } from '../files'

const PACK_AVATAR_EXT: Record<AvatarPackImageMime | 'application/json', string> = {
  'image/webp': 'webp',
  'image/png': 'png',
  'image/svg+xml': 'svg',
  'application/json': 'json',
}

export function packAvatarFileName(
  state: AvatarPackState | 'rig',
  mime: AvatarPackImageMime | 'application/json',
  bytes: Uint8Array,
): string {
  const digest = createHash('sha256').update(bytes).digest('hex').slice(0, 40)
  return `avatar-${state}-${digest}.${PACK_AVATAR_EXT[mime]}`
}

type RigFiles = Pick<Extract<BotAvatar, { kind: 'pack' }>, 'rigFile' | 'rigAssets'>

type AvatarFile = { name: string; maxBytes: number } & (
  | { kind: 'state'; state: AvatarPackState; mime: AvatarPackImageMime }
  | { kind: 'upload'; mime: BotAvatarMimeType }
  | { kind: 'sprite'; mime: AvatarPackImageMime }
  | { kind: 'rig'; mime: 'application/json' }
)

function avatarFile(name: string): AvatarFile | null {
  if (/[^a-z0-9.-]/.test(name)) return null
  const upload = /^avatar\.(png|webp|jpe?g)$/.exec(name)
  if (upload) {
    const mime =
      upload[1] === 'png' ? 'image/png' : upload[1] === 'webp' ? 'image/webp' : 'image/jpeg'
    return { name, kind: 'upload', mime, maxBytes: BOT_AVATAR_MAX_BYTES }
  }
  if (isAvatarRigFile(name)) {
    return { name, kind: 'rig', mime: 'application/json', maxBytes: AVATAR_RIG_MAX_STORED_BYTES }
  }
  const pack = /^avatar-([a-z]+)(?:-[0-9a-f]{40})?\.(png|webp|svg)$/.exec(name)
  if (!pack) return null
  const mime = pack[2] === 'png' ? 'image/png' : pack[2] === 'webp' ? 'image/webp' : 'image/svg+xml'
  const image = { name, mime, maxBytes: AVATAR_PACK_MAX_IMAGE_BYTES } as const
  if (isAvatarRigAsset(name)) return { ...image, kind: 'sprite' }
  const state = AVATAR_PACK_STATES.find((state) => state === pack[1])
  return state ? { ...image, kind: 'state', state } : null
}

export function avatarFileByteLimit(name: string): number | undefined {
  return avatarFile(name)?.maxBytes
}

export function isPackAvatarFileName(name: string): boolean {
  const file = avatarFile(name)
  return file !== null && file.kind !== 'upload'
}

function validFile(file: AvatarFile, bytes: Uint8Array): boolean {
  if (!bytes.length || bytes.length > file.maxBytes) return false
  if (file.kind === 'upload') return sniffBotAvatarMime(bytes) === file.mime
  if (file.kind === 'rig') return file.name === packAvatarFileName('rig', file.mime, bytes)
  if (!validateAvatarAssetBytes(bytes, file.mime).ok) return false
  const state = file.kind === 'state' ? file.state : 'rig'
  return (
    (file.kind === 'state' && file.name === `avatar-${state}.${PACK_AVATAR_EXT[file.mime]}`) ||
    file.name === packAvatarFileName(state, file.mime, bytes)
  )
}

function validRigReferences(bytes: Uint8Array, rig: RigFiles): boolean {
  try {
    const json = new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    const parsed = json.trimStart().startsWith('{') ? parseStoredAvatarRig(json) : null
    if (!parsed) return false
    const references = collectAvatarRigAssets(parsed)
    const declared = new Set(rig.rigAssets)
    return (
      references.length === (rig.rigAssets?.length ?? 0) &&
      references.every((name) => declared.has(name))
    )
  } catch {
    return false
  }
}

async function avatarDirectory(dir: string): Promise<boolean> {
  return (await lstat(path.dirname(dir))).isDirectory() && (await lstat(dir)).isDirectory()
}

async function readAvatarFile(dir: string, file: AvatarFile): Promise<Buffer | null> {
  const target = path.join(dir, file.name)
  if (!(await avatarDirectory(dir))) return null
  const before = await lstat(target)
  if (!before.isFile() || before.nlink !== 1 || before.size < 1 || before.size > file.maxBytes) {
    return null
  }
  const handle = await open(
    target,
    constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0),
  )
  try {
    const stat = await handle.stat()
    if (stat.dev !== before.dev || stat.ino !== before.ino || stat.size !== before.size) return null
    const bytes = await readBytes(handle, stat.size + 1)
    return bytes.length === stat.size ? bytes : null
  } finally {
    await handle.close()
  }
}

export async function avatarDataUrl(
  dir: string,
  name: string,
  motion?: RigFiles,
): Promise<string | null> {
  const file = avatarFile(name)
  if (!file) return null
  if (file.kind === 'rig' && motion?.rigFile !== name) return null
  if (file.kind === 'sprite' && !motion?.rigAssets?.includes(name)) return null
  const bytes = await readAvatarFile(dir, file).catch(() => null)
  // Older uploads can have a WebP name even when the browser encoded a PNG.
  if (!bytes || !(file.kind === 'upload' ? sniffBotAvatarMime(bytes) : validFile(file, bytes))) {
    return null
  }
  if (file.kind === 'rig' && (!motion || !validRigReferences(bytes, motion))) return null
  if (file.kind === 'sprite') {
    if (!motion?.rigFile) return null
    const rig = avatarFile(motion.rigFile)
    if (rig?.kind !== 'rig') return null
    const rigBytes = await readAvatarFile(dir, rig).catch(() => null)
    if (!rigBytes || !validFile(rig, rigBytes) || !validRigReferences(rigBytes, motion)) return null
  }
  return `data:${file.mime};base64,${bytes.toString('base64')}`
}

function referencedFiles(avatar: BotAvatar): Map<string, AvatarFile> {
  const files = new Map<string, AvatarFile>()
  if (avatar.kind !== 'image' && avatar.kind !== 'pack') return files
  const add = (name: string, kind: AvatarFile['kind'], state?: AvatarPackState) => {
    const file = avatarFile(name)
    if (!file || file.kind !== kind || (file.kind === 'state' && file.state !== state)) {
      throw invalidParams('Invalid Bot avatar filename.')
    }
    files.set(name, file)
  }
  if (avatar.kind === 'image') {
    add(avatar.file, 'upload')
    return files
  }
  add(avatar.file, 'state', 'idle')
  if (avatar.stateFiles?.idle !== undefined && avatar.stateFiles.idle !== avatar.file) {
    throw invalidParams('Conflicting idle images in Bot avatar.')
  }
  for (const state of AVATAR_PACK_STATES) {
    const name = avatar.stateFiles?.[state]
    if (name !== undefined) add(name, 'state', state)
  }
  if (avatar.rigFile !== undefined) add(avatar.rigFile, 'rig')
  if (avatar.rigAssets !== undefined && !avatar.rigFile) {
    throw invalidParams('Bot avatar sprites need a rig.')
  }
  for (const name of avatar.rigAssets ?? []) add(name, 'sprite')
  return files
}

function validReferencedFile(avatar: BotAvatar, file: AvatarFile, bytes: Uint8Array): boolean {
  return (
    validFile(file, bytes) &&
    (file.kind !== 'rig' || (avatar.kind === 'pack' && validRigReferences(bytes, avatar)))
  )
}

export async function hasAvatarFiles(dir: string, avatar: BotAvatar): Promise<boolean> {
  try {
    for (const file of referencedFiles(avatar).values()) {
      const bytes = await readAvatarFile(dir, file)
      if (!bytes || !validReferencedFile(avatar, file, bytes)) return false
    }
    return true
  } catch {
    return false
  }
}

export async function collectAvatarFiles(
  dir: string,
  avatar: BotAvatar,
  budget: { left: number },
): Promise<BotMoveAvatarFile[]> {
  const files: BotMoveAvatarFile[] = []
  for (const file of referencedFiles(avatar).values()) {
    const bytes = await readAvatarFile(dir, file).catch(() => null)
    if (!bytes || !validReferencedFile(avatar, file, bytes)) {
      throw new HostError(
        'conflict',
        'A Bot avatar file is missing or invalid. Choose the avatar again.',
      )
    }
    budget.left -= bytes.length
    if (budget.left < 0)
      throw new HostError('conflict', 'The Bot avatar exceeds the transfer limit.')
    files.push({ fileName: file.name, data: bytes.toString('base64') })
  }
  return files
}

export async function restoreMovedAvatar(
  dir: string,
  avatar: BotAvatar,
  bundle: Pick<BotMoveBundle, 'avatar' | 'avatarFiles'>,
): Promise<BotAvatar> {
  const primary = bundle.avatar
  const entries = bundle.avatarFiles ?? (primary ? [primary] : [])
  // A legacy sender may have sent only the idle image, or no image at all.
  if (!bundle.avatarFiles && (avatar.kind === 'pack' || avatar.kind === 'image')) {
    if (avatar.kind === 'pack' && avatar.rigFile) {
      throw invalidParams('A moving Bot needs all its motion files.')
    }
    if (!primary) {
      return {
        kind: 'preset',
        preset: 'fox',
        palette: (avatar.kind === 'pack' && avatar.palette) || 'fox',
      }
    }
    if (avatar.kind === 'pack') avatar = { ...avatar, stateFiles: { idle: avatar.file } }
  }
  const expected = referencedFiles(avatar)
  const idle =
    'file' in avatar ? entries.find((entry) => entry.fileName === avatar.file) : undefined
  if (
    entries.length !== expected.size ||
    (primary && (primary.fileName !== idle?.fileName || primary.data !== idle.data))
  ) {
    throw invalidParams('Incomplete or conflicting Bot avatar files.')
  }
  if (!entries.length) return avatar
  const files = entries.map(({ fileName, data }) => {
    const file = expected.get(fileName)
    if (!file || !expected.delete(fileName) || data.length > 4 * Math.ceil(file.maxBytes / 3)) {
      throw invalidParams('Unexpected Bot avatar file.')
    }
    const bytes = Buffer.from(data, 'base64')
    if (bytes.toString('base64') !== data) throw invalidParams('Invalid Bot avatar encoding.')
    return { fileName, bytes }
  })
  await writeAvatarFiles(dir, files, avatar.kind === 'pack' ? avatar : undefined)
  return avatar
}

export async function writeAvatarFiles(
  dir: string,
  entries: readonly { fileName: string; bytes: Uint8Array }[],
  motion?: RigFiles,
): Promise<void> {
  const checked = entries.map(({ fileName, bytes }) => {
    const file = avatarFile(fileName)
    if (!file || !validFile(file, bytes)) throw invalidParams('Invalid Bot avatar file.')
    if (
      file.kind === 'rig' &&
      (!motion || motion.rigFile !== fileName || !validRigReferences(bytes, motion))
    ) {
      throw invalidParams('The Bot avatar rig does not match its declared sprite files.')
    }
    return { file, bytes }
  })
  const sprites = checked.filter(({ file }) => file.kind === 'sprite')
  if (
    (motion?.rigFile && !checked.some(({ file }) => file.name === motion.rigFile)) ||
    (sprites.length > 0 && !motion?.rigFile) ||
    sprites.length !== (motion?.rigAssets?.length ?? 0) ||
    sprites.some(({ file }) => !motion?.rigAssets?.includes(file.name))
  ) {
    throw invalidParams('The Bot avatar is missing its rig or sprite files.')
  }
  const root = path.dirname(dir)
  await mkdir(root, { recursive: true })
  if (!(await lstat(root)).isDirectory()) throw invalidParams('Invalid Bots folder.')
  await mkdir(dir, { recursive: true })
  if (!(await lstat(dir)).isDirectory()) throw invalidParams('Invalid Bot folder.')
  const created: string[] = []
  try {
    for (const { file, bytes } of checked) {
      const target = path.join(dir, file.name)
      const handle = await open(target, 'wx').catch(async (error: NodeJS.ErrnoException) => {
        if (error.code === 'EEXIST' && (await readAvatarFile(dir, file))?.equals(bytes)) return null
        throw error
      })
      if (!handle) continue
      created.push(target)
      try {
        await handle.writeFile(bytes)
        await handle.sync()
      } finally {
        await handle.close()
      }
    }
  } catch (error) {
    for (const target of created) await rm(target, { force: true }).catch(() => {})
    throw error
  }
}
