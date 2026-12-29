import { useRef, useState } from 'react'
import { ArrowDown01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type {
  BotDelegationAction,
  BotDelegationPolicy,
  BotDelegationView,
  BotSpecialistView,
} from '@shared/bot-delegation'
import type { BotView } from '@shared/bots'
import { isHostOnline } from '@shared/remote/hosts'
import { Icon } from '@renderer/components/affect/app-shell'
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
import { Badge } from '@renderer/components/ui/badge'
import { RowText } from '@renderer/features/settings/rows'
import { Button } from '@renderer/components/ui/button'
import {
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
} from '@renderer/components/ui/collapsible'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@renderer/components/ui/select'
import { minutesLabel } from '@renderer/features/routines/model'
import { botEngineLabel } from '@renderer/lib/bot-ui-state'
import { errorCode, errorMessage, hostAt } from '@renderer/lib/host'
import { isWeb } from '@renderer/lib/platform'
import { useBotsStore } from '@renderer/stores/bots'
import { otherHosts, useHostsStore, useOtherHost } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import { BotDelegationPolicyForm } from './bot-delegation-policy'

type Draft = { revision: number; policy: BotDelegationPolicy | null }
type Confirmation = { revision: number } & (
  { action: 'clear' } | { action: 'revoke' | 'reassign'; role: BotSpecialistView }
)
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
  const [draft, setDraft] = useState<Draft | null>(null)
  const [confirmation, setConfirmation] = useState<Confirmation | null>(null)
  const [request, setRequest] = useState<RequestState>({ kind: 'idle' })
  const pending = useRef(false)
  const stale = draft !== null && draft.revision !== view.revision
  const blocked = offline || request.kind === 'pending' || request.kind === 'reload' || stale
  const { policy, roles, revision, automatic, automaticModel } = view
  const granted = !!policy || automatic === true
  const available = !!bot.coordination?.enabled && !bot.paused
  const status = !available ? 'inactive' : policy ? 'granted' : automatic ? 'automatic' : 'off'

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
      setDraft(null)
      setConfirmation(null)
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
      if (action.action === 'save') setDraft(null)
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
    <Collapsible className="k-row">
      <CollapsibleTrigger className="ui-sg-row group w-full cursor-pointer rounded-lg text-left hover:bg-accent focus-ring">
        <RowText
          name={t('title')}
          description={t(available ? 'summary' : 'requiresCoordination')}
        />
        <span className="ui-sg-control">
          <Badge variant={granted && available ? 'info' : 'neutral'}>{t(status)}</Badge>
          <span
            aria-hidden
            className="shrink-0 text-muted-foreground group-aria-expanded:rotate-180"
          >
            <Icon icon={ArrowDown01Icon} size={14} />
          </span>
        </span>
      </CollapsibleTrigger>
      <CollapsibleContent
        keepMounted
        className="min-w-0 px-4 pb-4 pt-1 text-control"
        aria-busy={request.kind === 'pending'}
      >
        <p className="text-small text-muted-foreground">
          {t('scope')} {t('sandbox')}
        </p>
        {available && automatic && (
          <p className="mt-1 break-words text-small text-muted-foreground">
            {automaticModel
              ? t('automaticHint', { model: botEngineLabel(automaticModel, home) })
              : t('needsModel')}
          </p>
        )}
        {offline && (
          <p className="mt-3 text-small text-muted-foreground" role="status">
            {t('offline')}
          </p>
        )}
        {(stale || request.kind === 'reload' || request.kind === 'edit') && (
          <div className="my-3 grid justify-items-start gap-1.5 rounded-lg border border-border px-3 py-2 text-small">
            <p className="text-destructive" role="alert">
              {stale ? t('stale') : 'message' in request ? request.message : null}
            </p>
            {(stale || request.kind === 'reload') && (
              <>
                <p>{t(draft ? 'reloadDraftHint' : 'reloadHint')}</p>
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  disabled={offline || request.kind === 'pending'}
                  onClick={() => void reload()}
                >
                  {t('reload')}
                </Button>
              </>
            )}
          </div>
        )}
        <div className="mt-3">
          {draft ? (
            <BotDelegationPolicyForm
              botId={bot.id}
              home={home}
              policy={draft.policy}
              botModels={!!view.botModels}
              initialModel={draft.policy ?? automaticModel ?? (view.botModels ? bot : undefined)}
              disabled={blocked}
              onCancel={
                request.kind === 'pending'
                  ? undefined
                  : () => {
                      setDraft(null)
                      if (request.kind === 'edit') setRequest({ kind: 'idle' })
                    }
              }
              onSave={(next) => void change({ action: 'save', policy: next }, draft.revision)}
            />
          ) : (
            <>
              {policy && (
                <div className="mb-3 grid gap-1 break-words text-small">
                  <p>
                    {t('policySummary', {
                      model: botEngineLabel(policy, home),
                      roles: policy.maxRoles,
                      concurrent: policy.maxConcurrent,
                      daily: policy.maxDaily,
                      duration: minutesLabel(policy.timeLimitMinutes),
                    })}
                  </p>
                  <p className="text-muted-foreground">{policy.categories.join(' · ')}</p>
                </div>
              )}
              <div className="flex flex-wrap gap-2">
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  disabled={blocked || !available}
                  onClick={() => setDraft({ policy, revision })}
                >
                  {t(policy ? 'edit' : 'setUp')}
                </Button>
                {automatic === false && !policy && (
                  <Button
                    type="button"
                    size="sm"
                    disabled={blocked || !available}
                    onClick={() => void change({ action: 'automatic' }, revision)}
                  >
                    {t('enableAutomatic')}
                  </Button>
                )}
                {granted && (
                  <Button
                    type="button"
                    size="sm"
                    variant="ghost"
                    disabled={blocked}
                    onClick={() => setConfirmation({ action: 'clear', revision })}
                  >
                    {t('clear')}
                  </Button>
                )}
              </div>
            </>
          )}
        </div>
        <div className="mt-4 grid gap-2 border-t border-border pt-3">
          <div className="flex flex-wrap items-baseline justify-between gap-x-2 gap-y-1">
            <h3 className="font-medium">{t('roles')}</h3>
            {(granted || roles.length > 0) && (
              <p className="text-small text-muted-foreground">
                {t('usage', { active: view.active, today: view.today })}
              </p>
            )}
          </div>
          {roles.length === 0 ? (
            <p className="text-small text-muted-foreground">{t('noRoles')}</p>
          ) : (
            <>
              <p className="text-small text-muted-foreground">{t('runningHint')}</p>
              <ul className="divide-y divide-border">
                {roles.map((role) => (
                  <li key={role.id} className="grid min-w-0 gap-1 py-2 break-words">
                    <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                      <span className="font-medium">{role.botName}</span>
                      <Badge variant="neutral">{t(`state.${role.status}`)}</Badge>
                    </div>
                    <p className="text-small">{role.responsibility}</p>
                    <p className="text-small text-muted-foreground">
                      {[
                        role.category,
                        role.project?.projectName ?? role.project?.projectPath,
                        t(`last.${role.lastStatus ?? 'none'}`),
                      ]
                        .filter(Boolean)
                        .join(' · ')}
                    </p>
                    {role.status !== 'revoked' && (
                      <div
                        role="group"
                        aria-label={t('manageRole', { name: role.botName })}
                        className="flex flex-wrap gap-1"
                      >
                        {granted && (
                          <Button
                            type="button"
                            size="sm"
                            variant="ghost"
                            disabled={blocked}
                            onClick={() =>
                              void change(
                                {
                                  action: role.status === 'active' ? 'pause' : 'resume',
                                  roleId: role.id,
                                },
                                revision,
                              )
                            }
                          >
                            {t(role.status === 'active' ? 'pause' : 'resume')}
                          </Button>
                        )}
                        {granted &&
                          role.active === 0 &&
                          view.alternatives.some(
                            (alternative) => alternative.botId !== role.botId,
                          ) && (
                            <Button
                              type="button"
                              size="sm"
                              variant="ghost"
                              disabled={blocked}
                              onClick={() =>
                                setConfirmation({ action: 'reassign', role, revision })
                              }
                            >
                              {t('reassign')}
                            </Button>
                          )}
                        <Button
                          type="button"
                          size="sm"
                          variant="ghost"
                          disabled={blocked}
                          onClick={() => setConfirmation({ action: 'revoke', role, revision })}
                        >
                          {t('revoke')}
                        </Button>
                      </div>
                    )}
                  </li>
                ))}
              </ul>
            </>
          )}
        </div>
      </CollapsibleContent>
      {confirmation && (
        <DelegationConfirmation
          confirmation={confirmation}
          view={view}
          disabled={blocked || confirmation.revision !== revision}
          onCancel={() => setConfirmation(null)}
          onAction={(action) => {
            setConfirmation(null)
            void change(action, confirmation.revision)
          }}
        />
      )}
    </Collapsible>
  )
}

function DelegationConfirmation({
  confirmation,
  view,
  disabled,
  onCancel,
  onAction,
}: {
  confirmation: Confirmation
  view: BotDelegationView
  disabled: boolean
  onCancel: () => void
  onAction: (action: BotDelegationAction) => void
}) {
  const { t } = useTranslation('bots', { keyPrefix: 'delegation' })
  const [target, setTarget] = useState<string | null>(null)
  const { action } = confirmation
  const alternatives =
    action === 'reassign'
      ? view.alternatives.filter((item) => item.botId !== confirmation.role.botId)
      : []
  const alternative = alternatives.find((item) => item.botId === target)
  const name = 'role' in confirmation ? confirmation.role.botName : ''
  const role =
    'role' in confirmation ? view.roles.find((item) => item.id === confirmation.role.id) : undefined
  const canConfirm = !disabled && (action !== 'reassign' || (!!alternative && role?.active === 0))

  return (
    <AlertDialog
      open
      onOpenChange={(open) => {
        if (!open) onCancel()
      }}
    >
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>{t(`confirm.${action}.title`, { name })}</AlertDialogTitle>
          <AlertDialogDescription>{t(`confirm.${action}.body`)}</AlertDialogDescription>
        </AlertDialogHeader>
        {action === 'reassign' && (
          <Select value={target} onValueChange={setTarget}>
            <SelectTrigger
              aria-label={t('alternative')}
              className="w-full max-w-full"
              disabled={disabled}
            >
              <SelectValue>{alternative?.name ?? t('alternative')}</SelectValue>
            </SelectTrigger>
            <SelectContent>
              {alternatives.map((item) => (
                <SelectItem key={item.botId} value={item.botId}>
                  {item.name}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        )}
        {disabled && (
          <p role="status" className="text-small text-muted-foreground">
            {t('confirmUnavailable')}
          </p>
        )}
        <AlertDialogFooter>
          <AlertDialogCancel>{t('cancel')}</AlertDialogCancel>
          <AlertDialogAction
            variant={action === 'reassign' ? 'default' : 'destructive'}
            disabled={!canConfirm}
            onClick={() => {
              if (action === 'clear') onAction({ action })
              else if (action === 'revoke') onAction({ action, roleId: confirmation.role.id })
              else if (alternative)
                onAction({ action, roleId: confirmation.role.id, targetBotId: alternative.botId })
            }}
          >
            {t(action)}
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  )
}
