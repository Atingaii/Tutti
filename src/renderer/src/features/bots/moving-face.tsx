import { useEffect, useMemo } from 'react'
import { useShallow } from 'zustand/react/shallow'
import {
  AVATAR_PACK_MAX_IMAGE_BYTES,
  isAvatarPackImageMime,
  normalizeAvatarAssetPath,
  validateAvatarAssetBytes,
} from '@shared/avatar-packs'
import {
  collectAvatarRigAssets,
  parseStoredAvatarRig,
  validateAvatarRig,
  type AvatarRig,
} from '@shared/avatar-rig'
import { avatarPackAssetKey, useAvatarPacksStore } from '@renderer/stores/avatar-packs'
import { useBotsStore } from '@renderer/stores/bots'
import { useOtherHost, useWorkspaceReadOnly } from '@renderer/stores/hosts'
import { BotRig } from './bot-rig'
import type { FaceProps } from './pack-face'

type Drawing = { rig: AvatarRig; paths: string[] }
type Source<T extends FaceProps['source']['kind']> = Extract<FaceProps['source'], { kind: T }>
type Resolved = { rig: AvatarRig; assets: Record<string, string> }

function readDrawing(raw: AvatarRig, assets?: Readonly<Record<string, string>>): Drawing | null {
  try {
    const paths = collectAvatarRigAssets(raw)
    if (
      !paths.every(
        (p) => normalizeAvatarAssetPath(p) === p && (!assets || Object.hasOwn(assets, p)),
      )
    )
      return null
    const checked = validateAvatarRig(raw, { allowedPackAssets: new Set(paths) })
    return checked.ok ? { rig: checked.rig, paths: checked.assets } : null
  } catch {
    return null
  }
}

// Only decoded pack images can become SVG image references, including on an older paired host.
function resolveDrawing(
  drawing: Drawing | null,
  urls: readonly (string | undefined)[],
): Resolved | null {
  if (!drawing || urls.length !== drawing.paths.length) return null
  const assets: Record<string, string> = {}
  for (const [index, path] of drawing.paths.entries()) {
    const url = urls[index]
    if (!url || url.length > 4 * Math.ceil(AVATAR_PACK_MAX_IMAGE_BYTES / 3) + 32) return null
    const head = /^data:(image\/[a-z+]+);base64,/.exec(url)
    if (!head || !isAvatarPackImageMime(head[1])) return null
    try {
      const bytes = Uint8Array.from(atob(url.slice(head[0].length)), (c) => c.charCodeAt(0))
      if (!validateAvatarAssetBytes(bytes, head[1]).ok) return null
    } catch {
      return null
    }
    assets[path] = url
  }
  return { rig: drawing.rig, assets }
}

function SavedFace({ source, face }: { source: Source<'saved'>; face: FaceProps }) {
  const { botId, file, sprites } = source
  const raw = useBotsStore((s) => s.avatars[botId + ':' + file])
  const host = useBotsStore((s) => s.homes[botId] ?? null)
  const away = useWorkspaceReadOnly(host, useOtherHost(host))
  const drawing = useMemo(() => {
    const rig = raw && parseStoredAvatarRig(raw)
    if (!rig) return null
    const paths = collectAvatarRigAssets(rig)
    return paths.every((p) => sprites?.includes(p)) ? { rig, paths } : null
  }, [raw, sprites])
  const urls = useBotsStore(
    useShallow((s) => drawing?.paths.map((p) => s.avatars[botId + ':' + p]) ?? []),
  )
  useEffect(() => {
    if (away) return
    const load = useBotsStore.getState().ensureAvatarLoaded
    if (!raw) void load(botId, file)
    else for (const path of drawing?.paths ?? []) void load(botId, path)
  }, [away, botId, host, file, raw, drawing])
  const resolved = useMemo(() => resolveDrawing(drawing, urls), [drawing, urls])
  return <Picture face={face} resolved={resolved} />
}

function InstalledFace({ source, face }: { source: Source<'installed'>; face: FaceProps }) {
  const { hostId, pack, rig } = source
  const away = useWorkspaceReadOnly(hostId, useOtherHost(hostId))
  const drawing = useMemo(() => readDrawing(rig), [rig])
  const urls = useAvatarPacksStore(
    useShallow(
      (s) => drawing?.paths.map((p) => s.assets[avatarPackAssetKey(hostId, pack, p)]) ?? [],
    ),
  )
  useEffect(() => {
    if (away || !drawing) return
    const load = useAvatarPacksStore.getState().ensureAsset
    for (const path of drawing.paths) void load(pack.id, path, hostId)
  }, [hostId, pack, away, drawing])
  const resolved = useMemo(() => resolveDrawing(drawing, urls), [drawing, urls])
  return <Picture face={face} resolved={resolved} />
}

function SampleFace({ source, face }: { source: Source<'sample'>; face: FaceProps }) {
  const { rig, assets } = source
  const resolved = useMemo(() => {
    const drawing = readDrawing(rig, assets)
    return resolveDrawing(drawing, drawing?.paths.map((p) => assets[p]) ?? [])
  }, [rig, assets])
  return <Picture face={face} resolved={resolved} />
}

function Picture({ face, resolved }: { face: FaceProps; resolved: Resolved | null }) {
  if (!resolved) return face.children
  return (
    <span
      className="block size-full"
      role="img"
      aria-label={face.name}
      data-avatar-rig={face.state}
    >
      <BotRig {...resolved} state={face.state} rests={face.rests} />
    </span>
  )
}

export default function MovingFace(face: FaceProps) {
  const { source } = face
  switch (source.kind) {
    case 'saved':
      return <SavedFace source={source} face={face} />
    case 'installed':
      return <InstalledFace source={source} face={face} />
    case 'sample':
      return <SampleFace source={source} face={face} />
  }
}
