import { lazy, Suspense } from 'react'
import { MotionConfig } from 'motion/react'
import { shownReduceMotion } from '@shared/settings'
import { ErrorBoundary } from '@renderer/components/ui/error-boundary'
import { themeNoMotion } from '@renderer/lib/theme-no-motion'
import { useSettingsStore } from '@renderer/stores/settings'
import { useThemesStore } from '@renderer/stores/themes'
import { App } from './app'

const DesktopWorkspace = lazy(async () => ({
  default: (await import('@renderer/features/account/desktop-workspace')).DesktopWorkspace,
}))

/** Every Motion animation honors the Reduce motion setting, and the OS setting under System. */
export function Root() {
  const reduceMotion = useSettingsStore((s) => shownReduceMotion(s.settings.appearance))
  const shownTheme = useThemesStore((s) => s.shown)
  // Re-read the cached token whenever the active theme changes; OS reduce-motion always wins.
  const noMotion = shownTheme !== null && themeNoMotion()
  return (
    <MotionConfig reducedMotion={reduceMotion === 'always' || noMotion ? 'always' : 'user'}>
      <ErrorBoundary label="root" reload className="h-svh bg-(--bg-app)">
        <App />
        {window.tutti.workspaceRequest && (
          <Suspense fallback={null}>
            <DesktopWorkspace />
          </Suspense>
        )}
      </ErrorBoundary>
    </MotionConfig>
  )
}
