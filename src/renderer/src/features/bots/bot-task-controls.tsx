import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { BotRequest, BotTaskControlParams } from '@shared/bots'
import { botTaskControlActions } from '@shared/bots'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@renderer/components/ui/alert-dialog'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage, hostAt } from '@renderer/lib/host'
import { useTaskWorkerOffline } from './use-task-worker-offline'

export function BotTaskControls({
  request,
  homeHost,
  offline,
  busy,
  onOpen,
}: {
  request: BotRequest
  homeHost: string | null
  offline: boolean
  busy: boolean
  onOpen: (request: BotRequest) => void
}) {
  const { t } = useTranslation('bots')
  const [confirm, setConfirm] = useState<BotTaskControlParams | null>(null)
  const [running, setRunning] = useState(false)
  const workerOffline = useTaskWorkerOffline(request)
  const actions = botTaskControlActions(request)
  const disabled = busy || running || offline || workerOffline
  if (actions.length === 0) return null

  const run = async (params: BotTaskControlParams) => {
    if (disabled) return
    setRunning(true)
    try {
      const result = await hostAt(homeHost, 'bots.controlTask', params)
      if (result.taskControl === 'taken_over') onOpen(request)
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    } finally {
      setRunning(false)
      setConfirm(null)
    }
  }

  return (
    <>
      {actions.map((action) => (
        <button
          key={action}
          type="button"
          className="kbp-td-btn kbp-td-btn--outline"
          disabled={disabled}
          title={offline || workerOffline ? t('taskControl.offline') : undefined}
          onClick={() => {
            const key = { requestId: request.id, updatedAt: request.updatedAt }
            if (action === 'take_over') setConfirm({ ...key, action, confirmed: true })
            else void run({ ...key, action })
          }}
        >
          {t(`taskControl.actions.${action}`)}
        </button>
      ))}
      <AlertDialog
        open={confirm !== null}
        onOpenChange={(open) => !open && !running && setConfirm(null)}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t('taskControl.confirmTitle')}</AlertDialogTitle>
            <AlertDialogDescription>
              {t('taskControl.confirmBody', { task: request.title })}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={running}>{t('tasks.cancelAction')}</AlertDialogCancel>
            <AlertDialogAction
              disabled={disabled}
              onClick={(event) => {
                event.preventDefault()
                if (confirm) void run(confirm)
              }}
            >
              {t('taskControl.actions.take_over')}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  )
}
