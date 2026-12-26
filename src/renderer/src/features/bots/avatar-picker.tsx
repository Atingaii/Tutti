// Workspace artwork travels through the same image upload as a custom avatar, so
// older hosts can store and return it without a new preset schema.

import { useEffect, useRef, useState, type ChangeEvent, type CSSProperties } from 'react'
import { ArrowRight01Icon, ImageUploadIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  resolveAvatarLocalizedName,
  type AvatarPackAvatar,
  type InstalledAvatarPack,
} from '@shared/avatar-packs'
import {
  BOT_AVATAR_EXT,
  BOT_AVATAR_TARGET_PX,
  encodeSquareAvatar,
  type EncodedSquareAvatar,
} from '@shared/bot-avatar-image'
import {
  BOT_AVATAR_MAX_BYTES,
  BOT_AVATAR_PALETTES,
  BOT_AVATAR_PRESETS,
  botAvatarPreset,
  type BotAvatar as BotAvatarSpec,
  type BotAvatarPalette,
} from '@shared/bots'
import { Icon } from '@renderer/components/affect/app-shell'
import {
  avatarPackHostKey,
  EMPTY_AVATAR_PACKS,
  useAvatarPacksStore,
} from '@renderer/stores/avatar-packs'
import { installedPreview, usePackImage } from './use-pack-image'
import { openMarketplace } from '@renderer/stores/view'
import { botHost } from '@renderer/lib/host'
import { Button } from '@renderer/components/ui/button'
import { Glyph } from '@renderer/features/shell/glyph'
import { usesWorkspaceAccount } from '@renderer/lib/platform'
import { winkfoldPacks, winkfoldPreset } from './winkfold'
import { BotAvatar, BotPresetGlyph } from './bot-avatar'
import './bot-editor.css'

type Tab = 'preset' | 'monogram' | 'upload'

const SWATCH_COLOR: Record<BotAvatarPalette, CSSProperties> = {
  fox: { backgroundColor: 'var(--bot-avatar-fox-fg)' },
  slate: { backgroundColor: 'var(--bot-avatar-slate-fg)' },
  sage: { backgroundColor: 'var(--bot-avatar-sage-fg)' },
  indigo: { backgroundColor: 'var(--bot-avatar-indigo-fg)' },
  amber: { backgroundColor: 'var(--bot-avatar-amber-fg)' },
  rose: { backgroundColor: 'var(--bot-avatar-rose-fg)' },
  cyan: { backgroundColor: 'var(--bot-avatar-cyan-fg)' },
  plum: { backgroundColor: 'var(--bot-avatar-plum-fg)' },
}

const TINTED_TILE_STYLE: Record<BotAvatarPalette, CSSProperties> = {
  fox: { backgroundColor: 'var(--bot-avatar-fox-bg)', color: 'var(--bot-avatar-fox-fg)' },
  slate: { backgroundColor: 'var(--bot-avatar-slate-bg)', color: 'var(--bot-avatar-slate-fg)' },
  sage: { backgroundColor: 'var(--bot-avatar-sage-bg)', color: 'var(--bot-avatar-sage-fg)' },
  indigo: { backgroundColor: 'var(--bot-avatar-indigo-bg)', color: 'var(--bot-avatar-indigo-fg)' },
  amber: { backgroundColor: 'var(--bot-avatar-amber-bg)', color: 'var(--bot-avatar-amber-fg)' },
  rose: { backgroundColor: 'var(--bot-avatar-rose-bg)', color: 'var(--bot-avatar-rose-fg)' },
  cyan: { backgroundColor: 'var(--bot-avatar-cyan-bg)', color: 'var(--bot-avatar-cyan-fg)' },
  plum: { backgroundColor: 'var(--bot-avatar-plum-bg)', color: 'var(--bot-avatar-plum-fg)' },
}

function PackTile({
  pack,
  avatar,
  hostId,
  name,
  style,
}: {
  pack: InstalledAvatarPack
  avatar: AvatarPackAvatar
  hostId: string | null
  name: string
  style: CSSProperties
}) {
  const { ref, src } = usePackImage(hostId, pack, avatar, 'idle')
  return (
    <span ref={ref} className="kbe-origami-btn__img overflow-hidden block" style={style}>
      {src && <img src={src} alt={name} draggable={false} className="h-full w-full object-cover" />}
    </span>
  )
}

export interface PendingAvatarUpload extends EncodedSquareAvatar {
  winkfold?: string
}

export interface PendingPackAvatarSelection {
  packId: string
  avatarId: string
  mode: AvatarPackAvatar['mode']
  palette?: BotAvatarPalette
  previewUrl: string | null
}

function drawSquareCanvas(bitmap: ImageBitmap, size: number): HTMLCanvasElement | null {
  const side = Math.min(bitmap.width, bitmap.height)
  const sx = Math.floor((bitmap.width - side) / 2)
  const sy = Math.floor((bitmap.height - side) / 2)
  const canvas = document.createElement('canvas')
  canvas.width = size
  canvas.height = size
  const ctx = canvas.getContext('2d')
  if (!ctx) return null
  ctx.imageSmoothingQuality = 'high'
  ctx.drawImage(bitmap, sx, sy, side, side, 0, 0, size, size)
  return canvas
}

function canvasHasTransparency(canvas: HTMLCanvasElement): boolean {
  const ctx = canvas.getContext('2d')
  if (!ctx) return true
  try {
    const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height)
    for (let i = 3; i < data.length; i += 4) {
      if (data[i]! < 255) return true
    }
    return false
  } catch {
    // If pixel access is restricted, keep alpha rather than risk flattening it into JPEG.
    return true
  }
}

async function compressSquareAvatar(file: File): Promise<PendingAvatarUpload | null> {
  const bitmap = await createImageBitmap(file)
  try {
    const primary = drawSquareCanvas(bitmap, BOT_AVATAR_TARGET_PX)
    if (!primary) return null
    return encodeSquareAvatar({
      hasTransparency: () => canvasHasTransparency(primary),
      toDataURL: (size, mime, quality) => {
        const canvas = size === BOT_AVATAR_TARGET_PX ? primary : drawSquareCanvas(bitmap, size)
        return canvas?.toDataURL(mime, quality) ?? ''
      },
    })
  } finally {
    bitmap.close()
  }
}

export function AvatarPicker({
  value,
  name,
  botId,
  hostId = botId ? botHost(botId) : null,
  pendingUpload,
  onChange,
  onUploadReady,
  onPackSelect,
}: {
  value: BotAvatarSpec
  name: string
  botId?: string
  hostId?: string | null
  pendingUpload: PendingAvatarUpload | null
  onChange: (next: BotAvatarSpec) => void
  onUploadReady: (upload: PendingAvatarUpload | null) => void
  onPackSelect?: (selection: PendingPackAvatarSelection) => void
}) {
  const { t, i18n } = useTranslation('bots')
  const picked = pendingUpload?.winkfold
  const selection = useRef(0)
  const [tab, setTab] = useState<Tab>(
    value.kind === 'image' && !picked
      ? 'upload'
      : value.kind === 'monogram'
        ? 'monogram'
        : 'preset',
  )
  const [uploadError, setUploadError] = useState<string | null>(null)
  const inputRef = useRef<HTMLInputElement>(null)
  const prevKindRef = useRef(value.kind)

  const hKey = avatarPackHostKey(hostId)
  const packs: InstalledAvatarPack[] = useAvatarPacksStore(
    (s) => s.packsByHost[hKey] ?? EMPTY_AVATAR_PACKS,
  )
  const packsEnabled = Boolean(onPackSelect)
  const refreshPacks = useAvatarPacksStore((s) => s.refresh)

  useEffect(() => {
    if (packsEnabled) void refreshPacks(hostId)
  }, [hostId, refreshPacks, packsEnabled])

  useEffect(() => {
    if (prevKindRef.current === value.kind) return
    prevKindRef.current = value.kind
    setTab(
      value.kind === 'image' && !picked
        ? 'upload'
        : value.kind === 'monogram'
          ? 'monogram'
          : 'preset',
    )
  }, [value.kind, picked])

  const currentPalette: BotAvatarPalette =
    value.kind === 'image'
      ? 'fox'
      : value.kind === 'pack'
        ? (value.palette ?? 'fox')
        : value.palette
  const currentPreset = (value.kind === 'preset' && botAvatarPreset(value.preset)) || 'fox'
  const chosen =
    picked ?? (value.kind === 'preset' ? winkfoldPreset(currentPreset, currentPalette) : null)
  const [pack, setPack] = useState(
    () =>
      winkfoldPacks.find((group) => group.images.some((image) => image.url === chosen)) ??
      winkfoldPacks[0]!,
  )
  const currentText =
    value.kind === 'monogram' ? value.text : [...(name.trim() || 'B')].slice(0, 2).join('')

  const paletteRow = (pick: (palette: BotAvatarPalette) => void) => (
    <div className="kbe-palette-row" role="radiogroup" aria-label={t('avatar.paletteLabel')}>
      {BOT_AVATAR_PALETTES.map((palette) => {
        const active = currentPalette === palette
        return (
          <button
            key={palette}
            type="button"
            role="radio"
            aria-checked={active}
            aria-label={t(`avatar.palettes.${palette}`)}
            title={t(`avatar.palettes.${palette}`)}
            data-active={active ? 'true' : undefined}
            onClick={() => pick(palette)}
            className="kbe-swatch"
            style={SWATCH_COLOR[palette]}
          />
        )
      })}
    </div>
  )

  const selectWinkfold = async (url: string) => {
    const ticket = ++selection.current
    setUploadError(null)
    try {
      const response = await fetch(url)
      if (!response.ok || response.headers.get('content-type')?.split(';')[0] !== 'image/png')
        throw new Error()
      const bytes = new Uint8Array(await response.arrayBuffer())
      if (ticket !== selection.current) return
      if (!bytes.length || bytes.length > BOT_AVATAR_MAX_BYTES) throw new Error()
      const dataBase64 = btoa(String.fromCharCode(...bytes))
      onUploadReady({ mimeType: 'image/png', dataBase64, previewUrl: url, winkfold: url })
      onChange({ kind: 'image', file: 'avatar.png' })
    } catch {
      if (ticket === selection.current) setUploadError(t('avatar.loadFailed'))
    }
  }

  const handleFile = async (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    setUploadError(null)
    const ticket = ++selection.current
    try {
      const compressed = await compressSquareAvatar(file)
      if (ticket !== selection.current) return
      if (!compressed) {
        setUploadError(t('avatar.uploadTooLarge'))
        return
      }
      onUploadReady(compressed)
      onChange({ kind: 'image', file: `avatar.${BOT_AVATAR_EXT[compressed.mimeType]}` })
    } catch {
      if (ticket === selection.current) setUploadError(t('avatar.uploadTooLarge'))
    }
  }

  const pickPackCharacter = (pack: InstalledAvatarPack, av: AvatarPackAvatar) => {
    selection.current++
    onUploadReady(null)
    const palette = av.mode === 'tinted' ? (av.defaultPalette ?? currentPalette) : undefined
    const previewUrl = installedPreview(hostId, pack, av)
    if (onPackSelect) {
      onPackSelect({
        packId: pack.id,
        avatarId: av.id,
        mode: av.mode,
        ...(palette ? { palette } : {}),
        previewUrl,
      })
    }
    onChange({
      kind: 'pack',
      packId: pack.id,
      avatarId: av.id,
      mode: av.mode,
      ...(palette ? { palette } : {}),
      file: `avatar-idle.${av.states.idle.split('.').pop() ?? 'svg'}`,
    })
  }

  const handlePaletteChange = (palette: BotAvatarPalette) => {
    if (value.kind === 'pack') {
      const pack = packs.find((p) => p.id === value.packId)
      const av = pack?.avatars.find((a) => a.id === value.avatarId)
      if (onPackSelect && pack && av && av.mode === 'tinted') {
        onPackSelect({
          packId: pack.id,
          avatarId: av.id,
          mode: av.mode,
          palette,
          previewUrl: installedPreview(hostId, pack, av),
        })
      }
      onChange({ ...value, palette })
      return
    }
    onChange({ kind: 'preset', preset: currentPreset, palette })
  }

  return (
    <>
      <div className="kbe-row kbe-row--attached">
        <span className="kbe-label">
          <b>{t('avatar.title')}</b>
          <small>{t(usesWorkspaceAccount ? 'avatar.winkfoldSubtitle' : 'avatar.subtitle')}</small>
        </span>
        <div className="kbe-seg" role="tablist" aria-label={t('avatar.title')}>
          {(
            [
              ['preset', usesWorkspaceAccount ? 'Winkfold' : t('avatar.tabPresets')],
              ['monogram', t('avatar.tabMonogram')],
              ['upload', t('avatar.tabUpload')],
            ] as const
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              role="tab"
              aria-selected={tab === id}
              data-active={tab === id ? 'true' : undefined}
              onClick={() => {
                selection.current++
                setUploadError(null)
                setTab(id)
                if (id === 'preset' && usesWorkspaceAccount) return
                if (id === 'preset') {
                  onUploadReady(null)
                  onChange({ kind: 'preset', preset: currentPreset, palette: currentPalette })
                } else if (id === 'monogram') {
                  onUploadReady(null)
                  onChange({
                    kind: 'monogram',
                    text: currentText || 'B',
                    palette: currentPalette,
                  })
                }
              }}
              className="kbe-seg__opt"
            >
              {label}
            </button>
          ))}
        </div>
      </div>

      <div className="kbe-subblock">
        {tab === 'preset' && usesWorkspaceAccount && (
          <>
            <div className="kbe-seg mb-2 w-full flex-wrap">
              {winkfoldPacks.map((group) => (
                <button
                  className="kbe-seg__opt grow px-1!"
                  key={group.pack}
                  type="button"
                  aria-pressed={pack === group}
                  data-active={pack === group ? 'true' : undefined}
                  onClick={() => setPack(group)}
                >
                  {group.pack}
                </button>
              ))}
            </div>
            <div key={pack.pack} className="max-h-64 overflow-y-auto overscroll-contain p-1">
              <div className="kbe-origami-grid">
                {pack.images.map(({ url, name: label }) => {
                  const active = chosen === url
                  return (
                    <button
                      key={url}
                      type="button"
                      title={label}
                      aria-label={label}
                      aria-pressed={active}
                      data-active={active ? 'true' : undefined}
                      onClick={() => void selectWinkfold(url)}
                      className="kbe-origami-btn"
                    >
                      <img
                        alt=""
                        className="kbe-origami-btn__img max-w-full object-cover"
                        loading="lazy"
                        draggable={false}
                        src={url}
                      />
                    </button>
                  )
                })}
              </div>
            </div>
            {uploadError && (
              <p role="alert" className="text-caption text-danger">
                {uploadError}
              </p>
            )}
          </>
        )}
        {tab === 'preset' && (
          <div className="flex flex-col gap-3">
            {!usesWorkspaceAccount && (
              <div className="kbe-origami-grid">
                {BOT_AVATAR_PRESETS.map((preset) => {
                  const active = value.kind === 'preset' && currentPreset === preset
                  return (
                    <button
                      key={preset}
                      type="button"
                      title={t(`avatar.presets.${preset}`)}
                      aria-pressed={active}
                      data-active={active ? 'true' : undefined}
                      onClick={() => onChange({ kind: 'preset', preset, palette: currentPalette })}
                      className="kbe-origami-btn"
                    >
                      <BotPresetGlyph
                        preset={preset}
                        palette={currentPalette}
                        className="kbe-origami-btn__img"
                      />
                      <span className="kbe-origami-btn__name">
                        {t(`avatar.shortPresets.${preset}`)}
                      </span>
                    </button>
                  )
                })}
              </div>
            )}
            {packs.map((pack) => (
              <div
                key={pack.id}
                className="border-t border-(--border-subtle) pt-3 flex flex-col gap-2"
              >
                <div className="flex items-center justify-between gap-2 text-caption">
                  <span className="font-medium text-(--text-primary)">{pack.name}</span>
                  <span className="text-(--text-tertiary)">
                    {t('avatar.packStatesCount', { count: pack.states.length })}
                  </span>
                </div>
                <div className="kbe-origami-grid">
                  {pack.avatars.map((av) => {
                    const active =
                      value.kind === 'pack' && value.packId === pack.id && value.avatarId === av.id
                    const avName = resolveAvatarLocalizedName(av.name, av.locales, i18n.language)
                    const tileStyle =
                      av.mode === 'tinted'
                        ? TINTED_TILE_STYLE[currentPalette]
                        : TINTED_TILE_STYLE.slate
                    return (
                      <button
                        key={av.id}
                        type="button"
                        title={avName}
                        aria-pressed={active}
                        data-active={active ? 'true' : undefined}
                        onClick={() => pickPackCharacter(pack, av)}
                        className="kbe-origami-btn"
                      >
                        <PackTile
                          hostId={hostId}
                          pack={pack}
                          avatar={av}
                          name={avName}
                          style={tileStyle}
                        />
                        <span className="kbe-origami-btn__name">{avName}</span>
                      </button>
                    )
                  })}
                </div>
              </div>
            ))}

            {(value.kind === 'pack' ? value.mode === 'tinted' : !usesWorkspaceAccount) &&
              paletteRow(handlePaletteChange)}

            <div className="flex items-center justify-between gap-2 border-t border-(--border-subtle) pt-2.5 text-caption text-(--text-tertiary)">
              <span>{t('avatar.packsHint')}</span>
              <button
                type="button"
                className="inline-flex shrink-0 items-center gap-1 font-medium text-(--control-on) hover:underline"
                onClick={() => openMarketplace({ tab: 'themes', hostId })}
              >
                {t('avatar.browsePacks')}
                <Icon icon={ArrowRight01Icon} size={13} />
              </button>
            </div>
          </div>
        )}

        {tab === 'monogram' && (
          <div className="kbe-monogram-bar">
            <div className="kbe-monogram-lead">
              <BotAvatar
                avatar={value}
                name={name || 'Bot'}
                botId={botId}
                imageDataUrl={pendingUpload?.previewUrl ?? null}
                size={40}
              />
              <input
                type="text"
                maxLength={2}
                aria-label={t('avatar.monogramLabel')}
                value={value.kind === 'monogram' ? value.text : currentText}
                onChange={(e) =>
                  onChange({
                    kind: 'monogram',
                    text: e.target.value.slice(0, 2) || 'B',
                    palette: currentPalette,
                  })
                }
                className="kbe-monogram-input"
              />
            </div>
            {paletteRow((palette) =>
              onChange({ kind: 'monogram', text: currentText || 'B', palette }),
            )}
          </div>
        )}

        {tab === 'upload' && (
          <div className="flex flex-col gap-2">
            <div className="kbe-upload-bar">
              <BotAvatar
                avatar={value}
                name={name || 'Bot'}
                botId={botId}
                imageDataUrl={pendingUpload?.previewUrl ?? null}
                size={44}
              />
              <div className="kbe-upload-meta">
                <b>{t('avatar.uploadTitle')}</b>
                <small>{t('avatar.uploadHint')}</small>
              </div>
              <input
                ref={inputRef}
                type="file"
                accept="image/png,image/jpeg,image/webp"
                className="hidden"
                onChange={(e) => void handleFile(e)}
              />
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => inputRef.current?.click()}
              >
                <Glyph icon={ImageUploadIcon} size={14} />
                {t('avatar.uploadButton')}
              </Button>
            </div>
            {uploadError && <p className="text-caption text-danger">{uploadError}</p>}
          </div>
        )}
      </div>
    </>
  )
}
