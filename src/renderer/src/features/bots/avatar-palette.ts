import type { CSSProperties } from 'react'
import type { BotAvatarPalette } from '@shared/bots'

/** Palette background/foreground token styles for monogram and subtle backing fills. */
export const PALETTE_STYLE: Record<BotAvatarPalette, CSSProperties> = {
  fox: { backgroundColor: 'var(--bot-avatar-fox-bg)', color: 'var(--bot-avatar-fox-fg)' },
  slate: { backgroundColor: 'var(--bot-avatar-slate-bg)', color: 'var(--bot-avatar-slate-fg)' },
  sage: { backgroundColor: 'var(--bot-avatar-sage-bg)', color: 'var(--bot-avatar-sage-fg)' },
  indigo: { backgroundColor: 'var(--bot-avatar-indigo-bg)', color: 'var(--bot-avatar-indigo-fg)' },
  amber: { backgroundColor: 'var(--bot-avatar-amber-bg)', color: 'var(--bot-avatar-amber-fg)' },
  rose: { backgroundColor: 'var(--bot-avatar-rose-bg)', color: 'var(--bot-avatar-rose-fg)' },
  cyan: { backgroundColor: 'var(--bot-avatar-cyan-bg)', color: 'var(--bot-avatar-cyan-fg)' },
  plum: { backgroundColor: 'var(--bot-avatar-plum-bg)', color: 'var(--bot-avatar-plum-fg)' },
}

/** The palette's paper, which an origami figure's facets are mixed from. */
const PAPER: Record<BotAvatarPalette, string> = {
  fox: 'var(--bot-avatar-fox-paper)',
  slate: 'var(--bot-avatar-slate-paper)',
  sage: 'var(--bot-avatar-sage-paper)',
  indigo: 'var(--bot-avatar-indigo-paper)',
  amber: 'var(--bot-avatar-amber-paper)',
  rose: 'var(--bot-avatar-rose-paper)',
  cyan: 'var(--bot-avatar-cyan-paper)',
  plum: 'var(--bot-avatar-plum-paper)',
}

export function figureStyle(palette: BotAvatarPalette): CSSProperties {
  const style = PALETTE_STYLE[palette] ?? PALETTE_STYLE.fox
  const paper = PAPER[palette] ?? PAPER.fox
  return { ...style, '--c': paper } as CSSProperties
}

export function packStyle(mode: 'tinted' | 'fullBleed', palette?: BotAvatarPalette) {
  return mode === 'tinted' ? figureStyle(palette ?? 'indigo') : PALETTE_STYLE.slate
}
