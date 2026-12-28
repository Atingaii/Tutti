import { useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import type { SessionSummary } from '@shared/agent-host'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogTitle,
  DialogDescription,
} from '@renderer/components/ui/dialog'
import { layerLabel } from '@renderer/lib/layer-launch'
import { LayerView } from './layer-view'

const loadWorkspace = () => import('./layer-workspace')

export function LayerPanel({
  summary,
  onClose,
  initialPage,
  children,
}: {
  summary: SessionSummary
  onClose?: () => void
  initialPage?: 'changes'
  children?: ReactNode
}) {
  const state = summary.layerfs
  if (!state) return null
  return (
    <LayerView load={loadWorkspace}>
      {(Workspace) => (
        <Workspace
          key={summary.id}
          summary={summary}
          state={state}
          initialPage={initialPage}
          onClose={onClose}
        >
          {children}
        </Workspace>
      )}
    </LayerView>
  )
}

export function LayerDialog({
  summary,
  initialPage,
  open,
  onOpenChange,
}: {
  summary: SessionSummary
  initialPage?: 'changes'
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation('session')
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-sm gap-0 p-1 [&>[data-slot=layerfs-load-error]]:mr-(--control-height) [&_[data-slot=layerfs-toolbar]]:mr-(--control-height) [&_[data-slot=layerfs-toolbar]]:pt-1">
        <DialogTitle className="sr-only">{t('layerfs.home')}</DialogTitle>
        <DialogDescription className="sr-only">
          {summary.title ?? t('layerfs.home')}
        </DialogDescription>
        <LayerPanel
          summary={summary}
          initialPage={initialPage}
          onClose={() => onOpenChange(false)}
        />
      </DialogContent>
    </Dialog>
  )
}

export function LayerUnavailable({ summary }: { summary: SessionSummary }) {
  const { t } = useTranslation('session')
  const [open, setOpen] = useState(false)
  if (!summary.layerfs) return null
  return (
    <div
      role="status"
      data-slot="session-recovery-bar"
      className="flex flex-wrap items-center justify-center gap-2 p-3 text-small text-secondary"
    >
      <span>
        LayerFS ·{' '}
        {summary.layerfs.dispatchPending
          ? t('layerfs.reason.dispatch')
          : layerLabel(summary.layerfs)}
      </span>
      <Button type="button" size="sm" onClick={() => setOpen(true)}>
        {t('layerfs.manage')}
      </Button>
      {open && <LayerDialog summary={summary} open onOpenChange={setOpen} />}
    </div>
  )
}
