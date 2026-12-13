// Workspace artwork travels through the same image upload as a custom avatar, so
// older hosts can store and return it without a new preset schema.

import { useEffect, useRef, useState, type ChangeEvent, type CSSProperties } from 'react'
import { ImageUploadIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  BOT_AVATAR_MAX_BYTES,
  BOT_AVATAR_PALETTES,
  BOT_AVATAR_PRESETS,
  botAvatarPreset,
  type BotAvatar as BotAvatarSpec,
  type BotAvatarMimeType,
  type BotAvatarPalette,
} from '@shared/bots'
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

export interface PendingAvatarUpload {
  mimeType: BotAvatarMimeType
  dataBase64: string
  previewUrl: string
  winkfold?: string
}

/** Center-crops an uploaded image to 160x160 and compresses it to <= 64 KB on canvas. */
async function compressSquareAvatar(file: File): Promise<PendingAvatarUpload | null> {
  const bitmap = await createImageBitmap(file)
  try {
    const side = Math.min(bitmap.width, bitmap.height)
    const sx = Math.floor((bitmap.width - side) / 2)
    const sy = Math.floor((bitmap.height - side) / 2)
    const target = 160
    const canvas = document.createElement('canvas')
    canvas.width = target
    canvas.height = target
    const ctx = canvas.getContext('2d')
    if (!ctx) return null
    ctx.drawImage(bitmap, sx, sy, side, side, 0, 0, target, target)

    const attempts: Array<{ mime: BotAvatarMimeType; quality: number }> = [
      { mime: 'image/webp', quality: 0.85 },
      { mime: 'image/webp', quality: 0.65 },
      { mime: 'image/jpeg', quality: 0.75 },
      { mime: 'image/jpeg', quality: 0.5 },
    ]
    for (const attempt of attempts) {
      const dataUrl = canvas.toDataURL(attempt.mime, attempt.quality)
      const base64 = dataUrl.split(',')[1] ?? ''
      const approxBytes = Math.ceil((base64.length * 3) / 4)
      if (approxBytes > 0 && approxBytes <= BOT_AVATAR_MAX_BYTES) {
        return { mimeType: attempt.mime, dataBase64: base64, previewUrl: dataUrl }
      }
    }
    return null
  } finally {
    bitmap.close()
  }
}

export function AvatarPicker({
  value,
  name,
  botId,
  pendingUpload,
  onChange,
  onUploadReady,
}: {
  value: BotAvatarSpec
  name: string
  botId?: string
  pendingUpload: PendingAvatarUpload | null
  onChange: (next: BotAvatarSpec) => void
  onUploadReady: (upload: PendingAvatarUpload | null) => void
}) {
  const { t } = useTranslation('bots')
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

  // Keep the active tab in sync when an external preset template replaces the avatar kind.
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

  const currentPalette: BotAvatarPalette = value.kind === 'image' ? 'fox' : value.palette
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
    try {
      const compressed = await compressSquareAvatar(file)
      if (!compressed) {
        setUploadError(t('avatar.uploadTooLarge'))
        return
      }
      onUploadReady(compressed)
      onChange({ kind: 'image', file: 'avatar.webp' })
    } catch {
      setUploadError(t('avatar.uploadTooLarge'))
    }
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
        {tab === 'preset' && !usesWorkspaceAccount && (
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
        {tab === 'preset' &&
          !usesWorkspaceAccount &&
          paletteRow((palette) => onChange({ kind: 'preset', preset: currentPreset, palette }))}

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
