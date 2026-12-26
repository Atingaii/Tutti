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

const PACK_AVATAR_EXT: Record<AvatarPackImageMime, string> = {
  'image/webp': 'webp',
  'image/png': 'png',
  'image/svg+xml': 'svg',
}

export function packAvatarFileName(
  state: AvatarPackState,
  mime: AvatarPackImageMime,
  bytes: Uint8Array,
): string {
  const digest = createHash('sha256').update(bytes).digest('hex').slice(0, 40)
  return `avatar-${state}-${digest}.${PACK_AVATAR_EXT[mime]}`
}

type AvatarFile =
  | { name: string; state: AvatarPackState; mime: AvatarPackImageMime }
  | { name: string; state: null; mime: BotAvatarMimeType }

function avatarFile(name: string): AvatarFile | null {
  const upload = /^avatar\.(png|webp|jpe?g)$/.exec(name)
  if (upload) {
    const mime =
      upload[1] === 'png' ? 'image/png' : upload[1] === 'webp' ? 'image/webp' : 'image/jpeg'
    return { name, state: null, mime }
  }
  const pack = /^avatar-([a-z]+)(?:-[0-9a-f]{40})?\.(png|webp|svg)$/.exec(name)
  if (!pack) return null
  const state = AVATAR_PACK_STATES.find((s) => s === pack[1])
  if (!state) return null
  const mime = pack[2] === 'png' ? 'image/png' : pack[2] === 'webp' ? 'image/webp' : 'image/svg+xml'
  return { name, state, mime }
}

export function isPackAvatarFileName(name: string): boolean {
  const file = avatarFile(name)
  return file !== null && file.state !== null
}

function validImage(file: AvatarFile, bytes: Uint8Array): boolean {
  if (file.state === null) {
    return bytes.byteLength <= BOT_AVATAR_MAX_BYTES && sniffBotAvatarMime(bytes) === file.mime
  }
  return (
    validateAvatarAssetBytes(bytes, file.mime).ok &&
    (file.name === `avatar-${file.state}.${PACK_AVATAR_EXT[file.mime]}` ||
      file.name === packAvatarFileName(file.state, file.mime, bytes))
  )
}

async function avatarDirectory(dir: string): Promise<boolean> {
  return (await lstat(path.dirname(dir))).isDirectory() && (await lstat(dir)).isDirectory()
}

async function readImage(dir: string, file: AvatarFile): Promise<Buffer | null> {
  const target = path.join(dir, file.name)
  const max = file.state === null ? BOT_AVATAR_MAX_BYTES : AVATAR_PACK_MAX_IMAGE_BYTES
  if (!(await avatarDirectory(dir))) return null
  const before = await lstat(target)
  if (!before.isFile() || before.nlink !== 1 || before.size < 1 || before.size > max) return null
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

export async function avatarDataUrl(dir: string, name: string): Promise<string | null> {
  const file = avatarFile(name)
  if (!file) return null
  const bytes = await readImage(dir, file).catch(() => null)
  // Older uploads can have a WebP name even when the browser encoded a PNG.
  if (!bytes || !(file.state === null ? sniffBotAvatarMime(bytes) : validImage(file, bytes))) {
    return null
  }
  return `data:${file.mime};base64,${bytes.toString('base64')}`
}

function referencedFiles(avatar: BotAvatar): Map<string, AvatarFile> {
  const files = new Map<string, AvatarFile>()
  if (avatar.kind !== 'image' && avatar.kind !== 'pack') return files
  const add = (name: string, state: AvatarPackState | null) => {
    const file = avatarFile(name)
    if (!file || file.state !== state) throw invalidParams('Invalid Bot avatar filename.')
    files.set(name, file)
  }
  add(avatar.file, avatar.kind === 'pack' ? 'idle' : null)
  if (avatar.kind === 'pack') {
    if (avatar.stateFiles?.idle !== undefined && avatar.stateFiles.idle !== avatar.file) {
      throw invalidParams('Conflicting idle images in Bot avatar.')
    }
    for (const state of AVATAR_PACK_STATES) {
      const name = avatar.stateFiles?.[state]
      if (name !== undefined) add(name, state)
    }
  }
  return files
}

export async function hasAvatarFiles(dir: string, avatar: BotAvatar): Promise<boolean> {
  try {
    for (const file of referencedFiles(avatar).values()) {
      const bytes = await readImage(dir, file)
      if (!bytes || !validImage(file, bytes)) return false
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
    const bytes = await readImage(dir, file).catch(() => null)
    if (!bytes || !validImage(file, bytes)) {
      throw new HostError(
        'conflict',
        'A Bot avatar image is missing or invalid. Choose the avatar again.',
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
  const images = entries.map(({ fileName, data }) => {
    if (
      !expected.delete(fileName) ||
      data.length > 4 * Math.ceil(AVATAR_PACK_MAX_IMAGE_BYTES / 3)
    ) {
      throw invalidParams('Unexpected Bot avatar file.')
    }
    const bytes = Buffer.from(data, 'base64')
    if (bytes.toString('base64') !== data) throw invalidParams('Invalid Bot avatar encoding.')
    return { fileName, bytes }
  })
  await writeAvatarFiles(dir, images)
  return avatar
}

export async function writeAvatarFiles(
  dir: string,
  images: readonly { fileName: string; bytes: Uint8Array }[],
): Promise<void> {
  const checked = images.map(({ fileName, bytes }) => {
    const file = avatarFile(fileName)
    if (!file || !validImage(file, bytes)) throw invalidParams('Invalid Bot avatar image.')
    return { file, bytes }
  })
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
        if (error.code === 'EEXIST' && (await readImage(dir, file))?.equals(bytes)) return null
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
