// Standalone account pages render the same icons before the host bridge or editor loads.
import { create } from 'zustand'
import { BUILTIN_THEME_ID, type Theme, type ThemesState } from '@shared/themes'
import { DEFAULT_CODE_THEMES, type CodeThemes } from '@renderer/lib/theme-code-defaults'

interface ThemesStore {
  state: ThemesState
  /** The theme that shows: the chosen one, or null while the built-in one or safe mode does. */
  shown: Theme | null
  /** Installed id of the shown theme, or null for the built-in theme / safe mode. */
  shownId: string | null
  /** Monotonic counter bumped whenever active theme assets or styles change (cache-buster). */
  revision: number
  /** Active light/dark code theme ids (bundled, lifted, package JSON, or built-in). */
  codeThemes: CodeThemes
}

export const useThemesStore = create<ThemesStore>()(() => ({
  state: { installed: [], chosen: BUILTIN_THEME_ID, failed: null },
  shown: null,
  shownId: null,
  revision: 0,
  codeThemes: DEFAULT_CODE_THEMES,
}))
