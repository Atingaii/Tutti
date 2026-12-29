import { useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { BotDelegationAction, BotDelegationView } from '@shared/bot-delegation'
import type { BotView } from '@shared/bots'
import { isHostOnline } from '@shared/remote/hosts'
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
import { RowLine, RowText } from '@renderer/features/settings/rows'
import { Button } from '@renderer/components/ui/button'
import { errorCode, errorMessage, hostAt } from '@renderer/lib/host'
import { isWeb } from '@renderer/lib/platform'
import { useBotsStore } from '@renderer/stores/bots'
import { otherHosts, useHostsStore, useOtherHost } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'

type RequestState = { kind: 'idle' | 'pending' } | { kind: 'edit' | 'reload'; message: string }

export function BotDelegation({
  bot,
  view,
  home,
}: {
  bot: BotView
  view: BotDelegationView
  home: string | null
}) {
  const { t } = useTranslation('bots', { keyPrefix: 'delegation' })
  const primaryWeb = isWeb && home === null
  const primaryId = useWebHostStore((s) => (primaryWeb ? s.host?.id : undefined))
  const primaryOnline = useWebHostStore((s) => !primaryWeb || isHostOnline(s.host?.connection))
  const peer = useOtherHost(home)
  const offline = !primaryOnline || (home !== null && !isHostOnline(peer?.connection))
  const [request, setRequest] = useState<RequestState>({ kind: 'idle' })
  const [confirmation, setConfirmation] = useState<number | null>(null)
  const pending = useRef(false)
  const blocked = offline || request.kind === 'pending' || request.kind === 'reload'
  const { policy, roles, revision, automatic } = view
  const available = !!bot.coordination?.enabled && !bot.paused

  // Only existing exceptions need an action. The ordinary automatic path has no settings.
  const paused = roles.filter((role) => role.status === 'paused')
  if (
    !available ||
    automatic === undefined ||
    (automatic && !paused.length && request.kind === 'idle')
  )
    return null

  function connected() {
    if (home !== null) {
      return isHostOnline(
        otherHosts(useHostsStore.getState()).find((host) => host.id === home)?.connection,
      )
    }
    const primary = useWebHostStore.getState().host
    return !primaryWeb || (primary?.id === primaryId && isHostOnline(primary?.connection))
  }

  function publish(next: BotView) {
    const { byId, homes, receiveBot } = useBotsStore.getState()
    const current = byId[bot.id]
    if (!current || (homes[bot.id] ?? null) !== home) return
    if (primaryWeb && useWebHostStore.getState().host?.id !== primaryId) return
    if (next.delegation && (current.delegation?.revision ?? -1) > next.delegation.revision) return
    receiveBot(next, home)
  }

  async function reload() {
    if (!connected() || pending.current) return
    pending.current = true
    setRequest({ kind: 'pending' })
    try {
      publish(await hostAt(home, 'bots.get', { botId: bot.id }))
      setRequest({ kind: 'idle' })
    } catch (error) {
      setRequest({ kind: 'reload', message: errorMessage(error) })
    } finally {
      pending.current = false
    }
  }

  async function change(action: BotDelegationAction, expected: number) {
    if (blocked || !connected() || pending.current) return
    const { byId, homes } = useBotsStore.getState()
    if ((homes[bot.id] ?? null) !== home || byId[bot.id]?.delegation?.revision !== expected) {
      setRequest({ kind: 'reload', message: t('stale') })
      return
    }
    pending.current = true
    setRequest({ kind: 'pending' })
    try {
      const next = await hostAt(home, 'bots.delegation', {
        botId: bot.id,
        revision: expected,
        ...action,
      })
      publish(next)
      setRequest({ kind: 'idle' })
    } catch (error) {
      const code = errorCode(error)
      setRequest({
        kind: code === 'invalid_params' ? 'edit' : 'reload',
        message: code === 'conflict' ? t('stale') : errorMessage(error),
      })
    } finally {
      pending.current = false
    }
  }

  return (
    <div aria-busy={request.kind === 'pending'} className="k-row">
      {!automatic && (
        <RowLine text={<RowText name={t(policy ? 'custom' : 'off')} />}>
          <Button
            variant="outline"
            size="sm"
            disabled={blocked}
            onClick={() => setConfirmation(revision)}
          >
            {t('enableAutomatic')}
          </Button>
        </RowLine>
      )}
      {automatic &&
        paused.map((role) => (
          <RowLine key={role.id} text={<RowText name={t('paused', { name: role.botName })} />}>
            <Button
              variant="outline"
              size="sm"
              disabled={blocked}
              onClick={() => void change({ action: 'resume', roleId: role.id }, revision)}
            >
              {t('resume')}
            </Button>
          </RowLine>
        ))}
      {'message' in request && (
        <RowLine
          text={
            <span role="alert" className="text-small text-danger">
              {request.message}
            </span>
          }
        >
          {request.kind === 'reload' && (
            <Button variant="outline" size="sm" disabled={offline} onClick={() => void reload()}>
              {t('reload')}
            </Button>
          )}
        </RowLine>
      )}
      <AlertDialog
        open={confirmation !== null}
        onOpenChange={(open) => {
          if (!open) setConfirmation(null)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t('confirmTitle')}</AlertDialogTitle>
            <AlertDialogDescription>
              {confirmation !== revision ? t('stale') : t('confirmHint')}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{t('cancel')}</AlertDialogCancel>
            <AlertDialogAction
              disabled={blocked || confirmation !== revision}
              onClick={() => {
                if (confirmation !== null) void change({ action: 'automatic' }, confirmation)
              }}
            >
              {t('enableAutomatic')}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  )
}
