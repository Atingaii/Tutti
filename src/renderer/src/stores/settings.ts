import { useSyncExternalStore } from 'react'
import {
  DEFAULT_SETTINGS,
  shownReduceMotion,
  type CodeSize,
  type ConversationWidth,
  type SettingsFile,
} from '@shared/settings'
import { showColorMode } from '@renderer/lib/color-mode'
import { applyLanguage } from '@renderer/lib/i18n'
import { invalidateThemeNoMotion, themeNoMotion } from '@renderer/lib/theme-no-motion'
import { onThemeStyleChange } from '@renderer/lib/theme-style'
import { applyUserFonts } from '@renderer/lib/user-fonts'
import { useSettingsStore, type SettingsStore } from './settings-store'
import { setThreadWidth } from './thread-width'

export { useSettingsStore, type SettingsStore }
export { applyUserFonts }

const darkQuery =
  typeof window !== 'undefined' && typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-color-scheme: dark)')
    : null

const reducedMotionQuery =
  typeof window !== 'undefined' && typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-reduced-motion: reduce)')
    : null

const reducedMotionListeners = new Set<() => void>()
let reducedMotionListening = false

function subscribeOsReducedMotion(listener: () => void): () => void {
  if (!reducedMotionQuery) return () => {}
  if (!reducedMotionListening) {
    reducedMotionListening = true
    reducedMotionQuery.addEventListener('change', () => {
      // The same media query also controls --motion-none. React may read it synchronously
      // before the theme cache receives its own change event.
      invalidateThemeNoMotion()
      for (const cb of reducedMotionListeners) cb()
    })
  }
  reducedMotionListeners.add(listener)
  return () => {
    reducedMotionListeners.delete(listener)
  }
}

function getOsReducedMotion(): boolean {
  return reducedMotionQuery?.matches ?? false
}

/** Applies the selected code font size preset onto `:root`. */
export function applyCodeSize(root: HTMLElement, size: CodeSize): void {
  root.dataset.codeSize = size
}

/** Applies the selected conversation width preset onto `:root`. */
export function applyConversationWidth(root: HTMLElement, width: ConversationWidth): void {
  root.dataset.conversationWidth = width
}

export function applyAppearance(settings: SettingsFile, fade = false): void {
  const root = document.documentElement
  const { theme, textSize, codeSize, conversationWidth, zoom, fonts } = settings.appearance
  const dark = theme === 'dark' || (theme === 'system' && (darkQuery?.matches ?? false))
  showColorMode(dark ? 'dark' : 'light', fade)
  root.dataset.textSize = textSize
  applyCodeSize(root, codeSize)
  applyConversationWidth(root, conversationWidth)
  root.dataset.reduceMotion = shownReduceMotion(settings.appearance)
  invalidateThemeNoMotion()
  root.style.setProperty('--zoom', String(zoom))
  applyUserFonts(root, fonts)
}

/**
 * Loads the settings, applies appearance as attributes on <html> and the language, and follows
 * every change.
 */
export async function initSettings(): Promise<void> {
  // A workspace can open Settings before its first host connects. The same WebSettings
  // instance later gains a link, so read again without subscribing or resetting twice.
  if (!followingSettings) {
    followingSettings = true
    followSettings()
  }
  const settings = await window.tutti.settings.get()
  useSettingsStore.setState({ settings, loaded: true })
  applyAppearance(settings)
  applyLanguage(settings.general.language)
}

let followingSettings = false

function followSettings(): void {
  applyAppearance(DEFAULT_SETTINGS)
  darkQuery?.addEventListener('change', () => {
    const { settings, loaded } = useSettingsStore.getState()
    applyAppearance(settings, loaded)
  })
  useSettingsStore.subscribe((state, previous) => {
    // The settings read at launch replace the defaults at once; later changes fade.
    if (state.settings.appearance !== previous.settings.appearance) {
      applyAppearance(state.settings, previous.loaded)
    }
    // Switching the preset after launch clears any prior drag override so it takes effect at once.
    if (
      previous.loaded &&
      state.settings.appearance.conversationWidth !== previous.settings.appearance.conversationWidth
    ) {
      setThreadWidth(null)
    }
    if (state.settings.general.language !== previous.settings.general.language) {
      applyLanguage(state.settings.general.language)
    }
  })
  window.tutti.settings.onChanged((settings) => useSettingsStore.setState({ settings }))
}

/** Whether reduced motion is active via app settings, OS preference, or the active theme. */
export function prefersReducedMotion(): boolean {
  return (
    shownReduceMotion(useSettingsStore.getState().settings.appearance) === 'always' ||
    (typeof document !== 'undefined' &&
      document.documentElement?.dataset?.reduceMotion === 'always') ||
    getOsReducedMotion() ||
    themeNoMotion()
  )
}

/** Subscribes to reduced motion (app setting, OS prefers-reduced-motion, or theme no-motion). */
export function usePrefersReducedMotion(): boolean {
  const always = useSettingsStore((s) => shownReduceMotion(s.settings.appearance) === 'always')
  const osReduced = useSyncExternalStore(subscribeOsReducedMotion, getOsReducedMotion, () => false)
  const themeReduced = useSyncExternalStore(onThemeStyleChange, themeNoMotion, () => false)
  return always || osReduced || themeReduced
}
