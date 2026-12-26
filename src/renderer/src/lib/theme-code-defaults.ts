import type { BundledTheme } from 'shiki'
import type { ThemeMode } from '@shared/themes'

export const KETTU_CODE_THEMES = { light: 'kettu-light', dark: 'kettu-dark' } as const
export type TuttiCodeTheme = (typeof KETTU_CODE_THEMES)[ThemeMode]
export type CodeTheme = BundledTheme | TuttiCodeTheme | (string & {})
export type CodeThemes = Record<ThemeMode, CodeTheme>

export const DEFAULT_CODE_THEMES: CodeThemes = KETTU_CODE_THEMES
