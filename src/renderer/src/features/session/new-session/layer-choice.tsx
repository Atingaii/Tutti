import { memo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Button } from '@renderer/components/ui/button'
import { toast } from '@renderer/components/ui/toast'
import { useHostLabel } from '@renderer/features/sidebar/host-label'
import { errorMessage } from '@renderer/lib/host'
import {
  forgetUnconfirmed,
  inspectIntent,
  layerRoute,
  outstanding,
  useLayerReceipts,
} from '@renderer/lib/layer-launch'
import { useHostPreferenceKey } from '@renderer/stores/hosts'
import { useSessionsStore } from '@renderer/stores/sessions'
import { openSession } from '@renderer/stores/view'

import { useLayerSupport, useCapability, type useLayerLaunch } from './use-layer-launch'

// Reading the preference never runs a mount test. The user starts that explicitly.
export function LayerVerification({ hostId }: { hostId: string | null }) {
  const { t } = useTranslation(['session', 'common'])
  const supported = useLayerSupport(hostId)
  const { value, verify, away } = useCapability(hostId, supported)
  const label = useHostLabel(hostId)
  return (
    <div className="flex max-w-sm flex-wrap items-center justify-end gap-1 text-right text-meta text-secondary">
      <span role="status">
        {label} ·{' '}
        {away
          ? t('common:errors.hostOffline')
          : !supported
            ? t('layerfs.reason.disabled')
            : !value
              ? t('layerfs.checking')
              : value.reason
                ? t(`layerfs.reason.${value.reason}`)
                : t('layerfs.verified', { version: value.version })}
      </span>
      {supported && (
        <Button type="button" size="sm" variant="quiet" onClick={verify} disabled={!value}>
          {t('layerfs.verify')}
        </Button>
      )}
    </div>
  )
}

export function LayerNote({
  launch,
  change,
  canWorktree,
}: {
  launch: ReturnType<typeof useLayerLaunch>
  change: (choice: 'local' | 'worktree') => void
  canWorktree: boolean
}) {
  const { t } = useTranslation('session')
  return (
    <div
      data-slot="layerfs-note"
      className="flex flex-wrap items-center justify-center gap-x-1.5 text-center text-meta text-secondary"
    >
      <span role="status" className="min-w-0 wrap-anywhere" title={launch.baseOid}>
        {launch.host} · {launch.message}
      </span>
      {launch.blocked && (
        <>
          {launch.canVerify && (
            <Button type="button" variant="quiet" size="sm" onClick={launch.verify}>
              {t('layerfs.verify')}
            </Button>
          )}
          <Button
            type="button"
            variant="quiet"
            size="sm"
            onClick={() => change(canWorktree ? 'worktree' : 'local')}
          >
            {t(canWorktree ? 'layerfs.changeWorktree' : 'layerfs.changeLocal')}
          </Button>
        </>
      )}
    </div>
  )
}

export const PreviousLayerSend = memo(function PreviousLayerSend({
  hostId,
  projectPath,
}: {
  hostId: string | null
  projectPath: string
}) {
  const { t } = useTranslation('session')
  const [busy, setBusy] = useState(false)
  useLayerReceipts((s) => s.revision)
  useHostPreferenceKey(hostId)
  const receipts = outstanding(hostId, projectPath)
  if (!receipts.length) return null
  const check = async (intentId: string, cancel: boolean) => {
    const route = layerRoute()
    setBusy(true)
    try {
      const summary = cancel
        ? await forgetUnconfirmed(hostId, projectPath, intentId)
        : (await inspectIntent(hostId, projectPath, intentId)).summary
      if (!route.current()) return
      if (summary) {
        useSessionsStore.getState().upsert(summary)
        openSession(summary.id, summary.projectPath)
      } else if (!cancel) toast(t('layerfs.uncertain'), undefined, { tone: 'warning' })
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="flex flex-wrap items-center justify-center gap-1 text-meta text-secondary">
      {t('layerfs.recovery', { count: receipts.length })}
      <Button
        type="button"
        variant="quiet"
        size="sm"
        disabled={busy}
        onClick={() => void check(receipts[0]!.intentId, false)}
      >
        {t('layerfs.checkResult')}
      </Button>
      <Button
        type="button"
        variant="quiet"
        size="sm"
        disabled={busy}
        onClick={() => void check(receipts[0]!.intentId, true)}
      >
        {t('layerfs.clearUnsent')}
      </Button>
    </div>
  )
})
