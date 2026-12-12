import { useTranslation } from 'react-i18next'
import { useLoadWatch, useLiveLoad } from '@renderer/stores/host-load'
import { useWorkspaceHost } from './use-workspace-host'
import { LoadColumns, HostMenuLoad } from './host-load'

export function WorkspaceMeters({
  hostId,
  online,
}: {
  hostId: string | null | undefined
  online: boolean
}) {
  const { t } = useTranslation('settings')
  useLoadWatch(hostId ?? null, online && hostId !== undefined)
  const live = useLiveLoad(hostId ?? null)
  if (online && hostId !== undefined && live) return <LoadColumns load={live.load} />
  return (
    <span className="k-load-cols text-muted-foreground">
      <span>{t('hosts.load.cpu')} —</span>
      <span>{t('hosts.load.mem')} —</span>
    </span>
  )
}

export function AccountLoad({ machine }: { machine: string | null }) {
  const { host, route } = useWorkspaceHost(machine)
  if (host?.connection.state !== 'online' || route === undefined) return null
  return <HostMenuLoad hostId={route} />
}
