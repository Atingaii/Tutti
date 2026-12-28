import { useEffect, useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Button } from '@renderer/components/ui/button'
import { Skeleton } from '@renderer/components/ui/skeleton'

type Load<T> = () => Promise<{ default: T }>

// Cache the module only. Each open still mounts a new panel and reads fresh host state.
const modules = new WeakMap<Load<unknown>, { default: unknown }>()

// Suspense can hold an already loaded popover behind its fallback for 300 ms.
export function LayerView<T>({
  load,
  children,
}: {
  load: Load<T>
  children: (view: T) => ReactNode
}) {
  const { t } = useTranslation(['session', 'common'])
  const [view, setView] = useState<{ default: T } | null | undefined>(
    () => modules.get(load) as { default: T } | undefined,
  )
  useEffect(() => {
    if (view !== undefined) return
    let active = true
    void load().then(
      (module) => {
        modules.set(load, module)
        if (active) setView(module)
      },
      () => {
        if (active) setView(null)
      },
    )
    return () => {
      active = false
    }
  }, [load, view])
  if (view) return children(view.default)
  if (view === undefined)
    return <Skeleton className="h-20 w-full" role="status" aria-label={t('common:loading')} />
  return (
    <div
      role="alert"
      data-slot="layerfs-load-error"
      className="flex flex-wrap items-center gap-2 p-3 text-small text-secondary"
    >
      {t('layerfs.loadFailed')}
      <Button type="button" variant="quiet" size="sm" onClick={() => setView(undefined)}>
        {t('common:actions.retry')}
      </Button>
    </div>
  )
}
