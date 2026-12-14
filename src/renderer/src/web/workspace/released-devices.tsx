import { useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Button } from '@renderer/components/ui/button'
import { workspaceWrite, type WorkspaceSnapshot } from './api'

interface Retired {
  id: string
  name: string
}

export function ReleasedDevices({ snapshot }: { snapshot: WorkspaceSnapshot }) {
  const { t } = useTranslation('web')
  const [devices, setDevices] = useState<Retired[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(false)
  const id = snapshot.sessionId
  const active = snapshot.machines.map((m) => m.id).join(',')
  useEffect(() => {
    let current = true
    void workspaceWrite('/manage', 'POST', { action: 'revoked' }, id)
      .then((r) => r.json())
      .then((data: { devices: Retired[] }) => {
        if (current) setDevices(data.devices)
      })
      .catch(() => {
        if (current) setError(true)
      })
    return () => {
      current = false
    }
  }, [id, active])
  async function unbind(device: Retired) {
    if (!window.confirm(t('workspace.account.confirmUnbind', { name: device.name }))) return
    setBusy(true)
    setError(false)
    try {
      await workspaceWrite(
        '/manage',
        'POST',
        { action: 'unbindOwn', id: device.id, confirm: device.id },
        id,
      )
      setDevices((d) => d.filter((m) => m.id !== device.id))
    } catch {
      setError(true)
    } finally {
      setBusy(false)
    }
  }
  if (!devices.length && !error) return null
  return (
    <section className="flex flex-col gap-2">
      <h3 className="font-medium">{t('workspace.account.released')}</h3>
      {devices.map((device) => (
        <div key={device.id} className="flex flex-wrap items-center justify-between gap-2">
          <span className="wrap-anywhere">
            {device.name} · {device.id.slice(0, 8)}
          </span>
          <Button variant="outline" disabled={busy} onClick={() => void unbind(device)}>
            {t('workspace.account.unbind')}
          </Button>
        </div>
      ))}
      {error && <p role="alert">{t('workspace.errors.request')}</p>}
    </section>
  )
}
