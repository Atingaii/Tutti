// Tutti Bot avatar: one of twelve origami animals that acts the Bot's state, a monogram in one
// of eight palettes, or an uploaded square image; a squircle (26% corner radius).

import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import {
  botAvatarPreset,
  type BotAvatar as BotAvatarSpec,
  type BotAvatarPalette,
  type BotAvatarPreset,
  type BotStatus,
} from '@shared/bots'
import { cn } from '@renderer/lib/utils'
import { useBotsStore } from '@renderer/stores/bots'
import { usePrefersReducedMotion } from '@renderer/stores/settings'
import { useInView } from '@renderer/features/artifacts/use-in-view'
import { usesWorkspaceAccount } from '@renderer/lib/platform'
import { useBeat } from './avatar-motion'
import { figureStyle, packStyle, PALETTE_STYLE } from './avatar-palette'
import { PackFace } from './pack-face'
import { winkfoldPreset } from './winkfold'
import { BotFigure, BotFigureMark, type FigureState } from './bot-figure'

export type BotAvatarSize =
  12 | 14 | 16 | 20 | 22 | 24 | 26 | 28 | 30 | 32 | 36 | 38 | 40 | 44 | 56 | 64

/** A preset's animal, resting, for the picker's grid. */
export function BotPresetGlyph({
  preset,
  palette,
  className,
}: {
  preset: BotAvatarPreset
  palette: BotAvatarPalette
  className?: string
}) {
  return (
    <span
      aria-hidden
      className={cn('relative block overflow-hidden rounded-[26%]', className)}
      style={figureStyle(palette)}
    >
      <BotFigure preset={preset} state="idle" small={false} marks={false} quiet />
    </span>
  )
}

const FIGURE_STATE: Record<BotStatus, FigureState> = {
  idle: 'idle',
  running: 'working',
  needs_you: 'needs',
  paused: 'paused',
}

/** How long the done flourish shows after a Bot's work ends, before it rests again. */
const DONE_MS = 1800

/** The figure's state: the Bot's status, and done for a moment when its work ends. */
function useFigureState(status: BotStatus | undefined): FigureState {
  const [seen, setSeen] = useState(status)
  const [done, setDone] = useState(false)
  if (seen !== status) {
    setSeen(status)
    setDone(seen === 'running' && (status === 'idle' || status === undefined))
  }
  useEffect(() => {
    if (!done) return
    const timer = window.setTimeout(() => setDone(false), DONE_MS)
    return () => window.clearTimeout(timer)
  }, [done])
  return done ? 'done' : (FIGURE_STATE[status ?? 'idle'] ?? 'idle')
}

/** Computes squircle radius (26%) and monogram font size for any standard avatar size. */
function boxGeometry(size: BotAvatarSize): { radius: number; fontSize: number } {
  const radius = size <= 12 ? 3.5 : Math.max(4, Math.round(size * 0.26))
  const fontSize = Math.max(8, Math.round(size * 0.44))
  return { radius, fontSize }
}

export interface BotAvatarProps {
  avatar: BotAvatarSpec
  name: string
  /** Required when avatar.kind === 'image' and loading the saved file from host storage. */
  botId?: string
  /** Direct data URL preview for unsaved uploads inside the Bot editor. */
  imageDataUrl?: string | null
  size?: BotAvatarSize
  status?: BotStatus
  /**
   * The sidebar names the state next to the avatar, so it needs no badge or corner mark.
   */
  surface?: 'app' | 'sidebar'
  className?: string
}

const DEFAULT_AVATAR: BotAvatarSpec = { kind: 'preset', preset: 'fox', palette: 'fox' }

// The image may already have a crop transform. Move its frame without changing the crop.
function LivePortrait({ state, children }: { state: FigureState; children: ReactNode }) {
  const ref = useRef<HTMLSpanElement>(null)
  const visible = useInView(ref)
  const reduced = usePrefersReducedMotion()
  const pose = visible && !reduced ? state : undefined
  useBeat(ref, pose === 'idle' || pose === 'needs' ? pose : undefined)
  return (
    <span ref={ref} className="block size-full" data-avatar-pose={pose}>
      {children}
    </span>
  )
}

/** Squircle Bot avatar; a preset's animal acts `status`, other kinds show it in a badge. */
export function BotAvatar({
  avatar: rawAvatar,
  name: rawName,
  botId,
  imageDataUrl,
  size = 32,
  status,
  surface = 'app',
  className,
}: BotAvatarProps) {
  const avatar = rawAvatar ?? DEFAULT_AVATAR
  const name = typeof rawName === 'string' ? rawName : ''
  const figureState = useFigureState(status)
  const packStateFile =
    avatar.kind === 'pack' ? (avatar.stateFiles?.[figureState] ?? avatar.file) : null
  const primaryFile = avatar.kind === 'image' || avatar.kind === 'pack' ? avatar.file : null
  const imageKey =
    botId && packStateFile
      ? `${botId}:${packStateFile}`
      : botId && primaryFile && typeof primaryFile === 'string'
        ? `${botId}:${primaryFile}`
        : null
  const fallbackKey =
    botId && avatar.kind === 'pack' && primaryFile && packStateFile !== primaryFile
      ? `${botId}:${primaryFile}`
      : null
  const cachedUrl = useBotsStore((s) => (imageKey ? s.avatars[imageKey] : undefined))
  const fallbackUrl = useBotsStore((s) => (fallbackKey ? s.avatars[fallbackKey] : undefined))
  const ensureAvatarLoaded = useBotsStore((s) => s.ensureAvatarLoaded)

  useEffect(() => {
    if (!botId || imageDataUrl) return
    const targetFile = packStateFile ?? primaryFile
    if (targetFile && !cachedUrl) {
      void ensureAvatarLoaded(botId, targetFile)
    }
    if (fallbackKey && primaryFile && !fallbackUrl) {
      void ensureAvatarLoaded(botId, primaryFile)
    }
  }, [
    botId,
    packStateFile,
    primaryFile,
    imageDataUrl,
    cachedUrl,
    fallbackKey,
    fallbackUrl,
    ensureAvatarLoaded,
  ])

  const { fontSize } = boxGeometry(size)
  const resolvedImage = imageDataUrl ?? cachedUrl ?? fallbackUrl ?? null
  // Older hosts still send the ids from before the animals.
  const preset = avatar.kind === 'preset' ? (botAvatarPreset(avatar.preset) ?? 'fox') : null
  const paletteStyle =
    avatar.kind === 'image'
      ? PALETTE_STYLE.slate
      : avatar.kind === 'pack'
        ? packStyle(avatar.mode, avatar.palette ?? 'fox')
        : preset
          ? figureStyle(avatar.palette)
          : (PALETTE_STYLE[avatar.palette] ?? PALETTE_STYLE.fox)
  const fallbackInitial = [...(name.trim() || 'B')].slice(0, 1).join('').toUpperCase()
  const paused = status === 'paused'
  const quiet = surface === 'sidebar'
  const live = size >= 28 && status !== undefined && !imageDataUrl
  const still = (quiet || size < 40) && !(live && figureState === 'working')
  const portrait = (image: ReactNode) =>
    live ? <LivePortrait state={figureState}>{image}</LivePortrait> : image
  // From 28 px up an animal names its state in its corner; smaller ones and the other kinds
  // keep the badge, and the sidebar row needs neither.
  const marks =
    !quiet && size >= 28 && ((!usesWorkspaceAccount && preset !== null) || avatar.kind === 'pack')
  const badge = quiet || marks ? undefined : status

  return (
    <span
      className={cn('relative inline-flex shrink-0 select-none', className)}
      style={
        {
          '--bot-avatar-base': `${size}px`,
          width: 'var(--bot-avatar-size, var(--bot-avatar-base))',
          height: 'var(--bot-avatar-size, var(--bot-avatar-base))',
        } as CSSProperties
      }
    >
      <span
        className={cn(
          'grid h-full w-full place-items-center overflow-hidden border border-(--border-subtle) font-semibold tracking-tight transition-opacity',
          size >= 28 && 'shadow-2xs',
          // With a corner mark the animal fades itself, so its sleeping z stays readable.
          paused && (marks ? 'grayscale' : 'opacity-55 grayscale'),
        )}
        style={{
          ...paletteStyle,
          borderRadius:
            size <= 12 ? '3.5px' : `max(4px, calc(var(--bot-avatar-size, ${size}px) * 0.26))`,
        }}
      >
        {(avatar.kind === 'image' || avatar.kind === 'pack') && resolvedImage ? (
          <span className="relative block h-full w-full">
            <PackFace
              name={name}
              source={
                avatar.kind === 'pack' && avatar.rigFile && botId && !imageDataUrl && size >= 28
                  ? { kind: 'saved', botId, file: avatar.rigFile, sprites: avatar.rigAssets }
                  : undefined
              }
              state={figureState}
              rests={figureState !== 'working' && (quiet || figureState !== 'needs')}
            >
              {portrait(
                <img
                  src={resolvedImage}
                  alt={name}
                  draggable={false}
                  className={cn('h-full w-full object-cover', paused && marks && 'opacity-65')}
                  style={
                    avatar.kind === 'image' && avatar.crop
                      ? {
                          transform: `translate(${avatar.crop.x}%, ${avatar.crop.y}%) scale(${avatar.crop.scale})`,
                        }
                      : undefined
                  }
                />,
              )}
            </PackFace>
            {avatar.kind === 'pack' && marks && (
              <span className="kbf" data-state={figureState} data-marks="">
                <BotFigureMark state={figureState} />
              </span>
            )}
          </span>
        ) : usesWorkspaceAccount && avatar.kind === 'preset' && preset ? (
          portrait(
            <img
              src={winkfoldPreset(preset, avatar.palette)}
              alt={name}
              draggable={false}
              className="size-full object-cover"
            />,
          )
        ) : preset ? (
          <span role="img" aria-label={name} className="relative block h-full w-full">
            <BotFigure
              preset={preset}
              state={figureState}
              small={size <= 24}
              marks={marks}
              quiet={still}
            />
          </span>
        ) : (
          <span style={{ fontSize, lineHeight: 1 }} className="uppercase">
            {avatar.kind === 'monogram' && typeof avatar.text === 'string' && avatar.text.trim()
              ? avatar.text.trim().slice(0, 2)
              : fallbackInitial}
          </span>
        )}
      </span>

      {/* Bottom-right status indicator (needs_you / running / paused; idle stays clean) */}
      {badge === 'needs_you' && (
        <span
          aria-hidden
          className={cn(
            'absolute -right-0.5 -bottom-0.5 rounded-full bg-(--attention-dot) ring-2',
            'ring-(--bg-app)',
            size <= 24 ? 'size-[7px]' : size <= 36 ? 'size-[9px]' : 'size-[10px]',
          )}
        />
      )}
      {badge === 'running' && (
        <span
          aria-hidden
          className={cn(
            'absolute -right-1 -bottom-0.5 inline-flex items-center gap-[1.5px] rounded-full bg-(--bg-raised) px-[3px] py-[2px] ring-1 ring-(--border-default)',
            size <= 24 && 'scale-90',
          )}
        >
          <span className="size-[3px] animate-pulse rounded-full bg-(--thread-fox)" />
          <span className="size-[3px] animate-pulse rounded-full bg-(--thread-fox) [animation-delay:150ms]" />
          <span className="size-[3px] animate-pulse rounded-full bg-(--thread-fox) [animation-delay:300ms]" />
        </span>
      )}
      {badge === 'paused' && (
        <span
          aria-hidden
          className={cn(
            'absolute -right-0.5 -bottom-0.5 grid place-items-center rounded-full bg-(--bg-subtle) text-(--text-tertiary) ring-2',
            'ring-(--bg-app)',
            size <= 24 ? 'size-[9px]' : 'size-[11px]',
          )}
        >
          <span className="flex gap-[1.5px]">
            <span className="h-[5px] w-[1.5px] rounded-full bg-current" />
            <span className="h-[5px] w-[1.5px] rounded-full bg-current" />
          </span>
        </span>
      )}
    </span>
  )
}
