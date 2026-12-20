import { useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Context, type Review } from './install-review-context'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { useHostScope } from '@renderer/stores/host-scope'
import { useHostName } from '@renderer/stores/window-host'

export function InstallReviewProvider({ children }: { children: ReactNode }) {
  const [pending, setPending] = useState<Review | null>(null)
  const { hostId } = useHostScope()
  const name = useHostName()
  const { t } = useTranslation('marketplace')
  return (
    <Context.Provider value={setPending}>
      {children}
      <Dialog
        open={pending !== null}
        onOpenChange={(open) => {
          if (!open) setPending(null)
        }}
      >
        {pending && (
          <DialogContent>
            <DialogHeader>
              <DialogTitle>{t('multi.review')}</DialogTitle>
              <DialogDescription>{t('multi.target', { host: name(hostId) })}</DialogDescription>
            </DialogHeader>
            <div className="rounded-lg border border-border p-3 text-ui break-words">
              <p className="font-medium">
                {pending.item.name} {pending.item.version}
              </p>
              <p className="text-secondary">
                {pending.item.official
                  ? t('multi.official', { publisher: 'Kettu' })
                  : t('multi.community')}{' '}
                · @{pending.item.handle}
              </p>
            </div>
            <p className="text-small text-secondary">
              {pending.item.kind === 'workflow' ? t('multi.pending') : t('multi.trust')}
            </p>
            <DialogFooter>
              <Button variant="outline" onClick={() => setPending(null)}>
                {t('multi.cancel')}
              </Button>
              <Button
                onClick={() => {
                  setPending(null)
                  pending.run()
                }}
              >
                {t('row.install')}
              </Button>
            </DialogFooter>
          </DialogContent>
        )}
      </Dialog>
    </Context.Provider>
  )
}
