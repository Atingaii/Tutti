import { useEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'motion/react'
import { useTranslation } from 'react-i18next'
import { BROWSER_PAIRING_PATH } from '@shared/remote/pairing'
import { BrandMark } from '@renderer/components/brand'
import { Button, buttonVariants } from '@renderer/components/ui/button'
import { preloadWhenIdle } from '@renderer/features/session/markdown/preload'
import { isRelayPage, isWeb, isWorkspace } from '@renderer/lib/platform'
import { useProjectsStore } from '@renderer/stores/projects'
import { useViewStore } from '@renderer/stores/view'
import { isWorkspacePair } from '@renderer/web/browser-env'

// --duration-slow and --ease-out-quart.
const SLOW = 0.3
const EASE = [0.165, 0.84, 0.44, 1] as const
const WEB_RECOVERY_DELAY_MS = 8_000
const workspaceOpening = isWorkspace && !isWorkspacePair

/**
 * Hides the whole window until launch knows what to show: the fox breathing on the window's
 * background, fading out over the shell laid out beneath. A failed load lifts it for the main
 * area's Retry.
 */
export function LaunchCover() {
  const { t } = useTranslation('shell')
  const { t: web } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const launching = useViewStore((s) => s.main.kind === 'launch')
  const failed = useProjectsStore((s) => s.error !== null)
  const shown = launching && !failed
  const [recovery, setRecovery] = useState(false)
  useEffect(() => {
    if (!isWeb || workspaceOpening || !shown) return
    const timer = window.setTimeout(() => setRecovery(true), WEB_RECOVERY_DELAY_MS)
    return () => window.clearTimeout(timer)
  }, [shown])
  useLifted(shown)
  // The signed-in workspace owns one continuous cover starting before authentication.
  if (workspaceOpening) return null
  return (
    <AnimatePresence>
      {shown && (
        <motion.div
          key="launch-cover"
          role="status"
          exit={{ opacity: 0 }}
          transition={{ duration: SLOW, ease: EASE }}
          className="fixed inset-0 z-50 flex flex-col items-center justify-center gap-4 bg-sidebar px-4 pb-10 app-region-drag"
        >
          <BrandMark className="size-14 animate-breathe" />
          {recovery ? (
            <div className="flex max-w-md flex-col items-center gap-4 text-center app-region-no-drag">
              <p className="text-sm text-secondary">{web('connection.stillWaiting')}</p>
              <div className="flex flex-wrap justify-center gap-2">
                <Button variant="outline" onClick={() => location.reload()}>
                  {common('actions.retry')}
                </Button>
                {isRelayPage && (
                  <a
                    className={buttonVariants({ variant: 'ghost' })}
                    href={`${BROWSER_PAIRING_PATH}?${isWorkspacePair ? 'legacy=1&' : ''}choose=1`}
                  >
                    {web('connection.chooseComputer')}
                  </a>
                )}
                {isWorkspacePair && (
                  <a className={buttonVariants({ variant: 'ghost' })} href="/">
                    {web('workspace.title')}
                  </a>
                )}
              </div>
            </div>
          ) : (
            <span className="sr-only">{t('launch.starting')}</span>
          )}
        </motion.div>
      )}
    </AnimatePresence>
  )
}

/**
 * Once the cover first lifts: tells main, for the launch budget, on the frame that shows the
 * shell, then loads the thread's renderers while the window is idle.
 */
function useLifted(shown: boolean) {
  const lifted = useRef(false)
  useEffect(() => {
    if (shown || lifted.current) return
    lifted.current = true
    requestAnimationFrame(() => requestAnimationFrame(() => window.tutti.app.reportInteractive()))
    preloadWhenIdle()
  }, [shown])
}
