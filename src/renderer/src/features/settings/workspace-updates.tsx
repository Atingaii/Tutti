import { useEffect } from 'react'
import { useTranslation } from 'react-i18next'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Empty, EmptyDescription } from '@renderer/components/ui/empty'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { useWebHostStore } from '@renderer/stores/web-host'
import { ComputerUpdateControl } from '@renderer/web/workspace/computer-update'

export function WorkspaceUpdates() {
  const { t } = useTranslation('web')
  const list = useWorkspaceStore((s) => s.computers)
  const primaryOnline = useWebHostStore((s) => s.host?.connection.state === 'online')
  useEffect(() => {
    useWorkspaceStore.setState({ computersOpen: true })
    return () => useWorkspaceStore.setState({ computersOpen: false, computers: null })
  }, [])
  if (!list) return <Skeleton className="mx-4 my-3 h-12" />
  const computers = list.currentId
    ? [
        { id: list.currentId, name: list.current, status: primaryOnline ? 'online' : 'offline' },
        ...list.others,
      ]
    : list.others
  if (!computers.length)
    return (
      <Empty>
        <EmptyDescription>{t('workspace.computers.draftHint')}</EmptyDescription>
      </Empty>
    )
  return (
    <div className="divide-y divide-border">
      {computers.map(({ id, name, status }) => (
        <div key={id} className="flex flex-wrap items-center justify-between gap-2 px-4 py-3">
          <span className="min-w-0 text-ui font-medium wrap-anywhere">{name}</span>
          {list.updates[id] ? (
            <ComputerUpdateControl
              info={list.updates[id]}
              impact={() => list.impact(id)}
              request={(target) => list.update(id, target)}
              computerName={name}
              online={status === 'online'}
            />
          ) : (
            <span className="text-small text-muted-foreground">
              {t('workspace.update.unreported')}
            </span>
          )}
        </div>
      ))}
    </div>
  )
}
