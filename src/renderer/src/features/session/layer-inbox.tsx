import { useImperativeHandle, useState, type Ref } from 'react'
import { LAYER_READ_TTL_MS } from '@shared/layerfs'
import { useTranslation } from 'react-i18next'
import { Button } from '@renderer/components/ui/button'
import { hostAt, sessionHost } from '@renderer/lib/host'
import { useSessionsStore } from '@renderer/stores/sessions'
import { LayerDialog } from './layer-dialog'
import { useLayerExpiry, useLayerRead } from './use-layer-read'

export function LayerInbox({
  ref,
  sessionId,
  token,
  choose,
  available,
}: {
  ref: Ref<{ token?: string }>
  sessionId: string
  token?: string
  choose: (token?: string) => void
  available: boolean
}) {
  const { t } = useTranslation('session')
  const [open, setOpen] = useState(false)
  const summary = useSessionsStore((s) => (open ? s.byId[sessionId] : undefined))
  const read = useLayerRead(sessionId, 'unread', () =>
    hostAt(sessionHost(sessionId), 'layerfs.query', { sessionId, unread: true }),
  )
  const { data, started, error, away, refresh } = read
  const selected = !!token && token === data?.watermark
  const renew = started && data?.brief ? started + LAYER_READ_TTL_MS : undefined
  useLayerExpiry(read, data?.expiresAt, selected ? renew : undefined)
  useImperativeHandle(ref, () => ({ token: selected ? token : undefined }), [selected, token])
  const changed = !!token && !selected
  const missing = error || (!data?.events.length && data?.complete === false)
  if (!token && !data?.events.length && !error && !open && data?.complete !== false) return null
  return (
    <div
      className="flex min-w-0 flex-wrap items-center gap-1 px-2 pt-1 text-meta text-secondary"
      data-slot="layerfs-inbox"
    >
      <span role="status" className="min-w-0 flex-1 wrap-anywhere">
        {changed
          ? t('layerfs.attachmentChanged')
          : missing
            ? t('layerfs.notLoaded')
            : data && data.unread > 0
              ? t(data.complete ? 'layerfs.related' : 'layerfs.someRelated', { count: data.unread })
              : null}
      </span>
      {missing && !away && (
        <Button type="button" size="sm" variant="quiet" onClick={refresh}>
          {t('layerfs.refresh')}
        </Button>
      )}
      {!!data?.events.length && (
        <Button type="button" variant="quiet" size="sm" onClick={() => setOpen(true)}>
          {t('layerfs.inspect')}
        </Button>
      )}
      {(token || data?.brief) && (
        <Button
          type="button"
          variant="quiet"
          size="sm"
          aria-pressed={selected}
          disabled={!token && !available}
          onClick={() => {
            if (!token && renew && Date.now() >= renew) {
              refresh()
              return
            }
            choose(token ? undefined : data?.watermark)
          }}
        >
          {t(token ? 'layerfs.detach' : 'layerfs.attach')}
        </Button>
      )}
      {selected && (
        <details className="basis-full">
          <summary className="cursor-pointer">{t('layerfs.attachmentHint')}</summary>
          <pre className="max-h-24 overflow-y-auto text-meta whitespace-pre-wrap wrap-anywhere">
            {data.brief}
          </pre>
        </details>
      )}
      {open && summary && (
        <LayerDialog summary={summary} open initialPage="changes" onOpenChange={setOpen} />
      )}
    </div>
  )
}
