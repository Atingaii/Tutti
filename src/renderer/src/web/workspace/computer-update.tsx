import type { UpdateImpact } from './session'
import { useState, useRef } from 'react'
import { ComputerIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Button } from '@renderer/components/ui/button'
import {
  Popover,
  PopoverContent,
  PopoverDescription,
  PopoverTitle,
  PopoverTrigger,
} from '@renderer/components/ui/popover'
import { Spinner } from '@renderer/components/ui/spinner'
import { Glyph } from '@renderer/features/shell/glyph'
import { NoticeCard } from '@renderer/features/updates/update-notice'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import type { ComputerUpdate } from './api'

export function ComputerUpdateNotice() {
  const notice = useWorkspaceStore((s) => s.updateNotice)
  return (
    notice && (
      <ComputerUpdateControl
        key={notice.id + ':' + notice.info.target}
        {...notice}
        compact={notice}
      />
    )
  )
}

export function ComputerUpdateControl({
  info,
  request,
  online,
  compact,
  computerName,
  impact,
}: {
  impact?: () => Promise<UpdateImpact>
  computerName?: string
  info?: ComputerUpdate
  request: (target?: number) => Promise<void>
  online: boolean
  compact?: { name: string; dismiss: () => void }
}) {
  const { t } = useTranslation('web')
  const [progress, setProgress] = useState<'sending' | 'error' | null>(null)
  const [confirmation, confirm] = useState<number | null>(null)
  const [queued, markQueued] = useState<number | null>(null)
  const [work, setWork] = useState<UpdateImpact | 'loading' | 'failed'>('loading')
  const requestId = useRef(0)
  const showImpact = (open: boolean) => {
    const id = ++requestId.current
    confirm(open && info ? info.target : null)
    if (!open || !impact) return
    setWork('loading')
    void impact().then(
      (result) => {
        if (requestId.current === id) setWork(result)
      },
      () => {
        if (requestId.current === id) setWork('failed')
      },
    )
  }
  if (!info) return null
  const { state, target, migration, revision } = info
  const waiting = progress === 'sending' || state === 'pending'
  const run = async (force = false) => {
    if ((waiting && !force) || !online || progress === 'sending') return
    setProgress('sending')
    try {
      await request(force ? target : undefined)
      if (force) markQueued(target)
      setProgress(null)
    } catch {
      setProgress('error')
    }
  }
  const label = waiting
    ? 'pending'
    : progress === 'error'
      ? revision
        ? 'error'
        : 'legacyError'
      : state !== 'available'
        ? state
        : migration
          ? 'migration'
          : !revision
            ? 'legacy'
            : 'available'
  const status =
    info.waiting && (waiting || state === 'deferred')
      ? t(`workspace.update.wait.${info.waiting}`)
      : t(`workspace.update.${label}`)
  const hint = t(revision ? 'workspace.update.hint' : 'workspace.update.bootstrap')
  const failed = label === 'failed' || label === 'error' || label === 'legacyError'
  const versions =
    revision && !waiting ? (
      <span className="font-mono text-muted-foreground">
        {revision}
        {revision < target && ` → ${target}`}
      </span>
    ) : null
  const automatic = revision && revision < target && !failed
  const action = state !== 'current' && !waiting && !automatic && (
    <Button
      size={compact ? 'xs' : 'sm'}
      variant="secondary"
      disabled={!online}
      onClick={() => void run()}
      aria-label={t('workspace.update.now')}
      title={hint}
    >
      {t(compact ? 'workspace.update.short' : 'workspace.update.now')}
    </Button>
  )
  if (compact) {
    const title = t('workspace.update.title', { name: compact.name })
    return (
      <Popover>
        <NoticeCard
          icon={waiting ? <Spinner className="size-4" /> : <Glyph icon={ComputerIcon} size={16} />}
          label={title}
          text={<span className="block truncate">{compact.name}</span>}
          below={
            <span
              role="status"
              className={`truncate text-small ${failed ? 'text-destructive' : 'text-(--shell-muted)'}`}
            >
              {status}
            </span>
          }
          action={action}
          onDismiss={compact.dismiss}
          opener={<PopoverTrigger />}
        />
        <PopoverContent
          side="right"
          align="end"
          sideOffset={16}
          className="max-w-[calc(100vw-2rem)] gap-1.5 p-3"
        >
          <PopoverTitle className="wrap-anywhere">{title}</PopoverTitle>
          <span className="text-xs">
            {status} {versions}
          </span>
          <PopoverDescription>{hint}</PopoverDescription>
        </PopoverContent>
      </Popover>
    )
  }
  return (
    <div
      className="mt-0.5 flex min-w-0 flex-wrap items-center gap-2 text-small"
      role="status"
      title={revision ? t('workspace.update.revision', { revision }) : undefined}
    >
      <span
        className={
          failed
            ? 'text-destructive'
            : state === 'current'
              ? 'text-muted-foreground'
              : 'text-primary'
        }
      >
        {waiting && <Spinner className="mr-1 inline size-3" />}
        {status}
      </span>
      {state !== 'current' && versions}
      {action}
      {online &&
        revision !== null &&
        revision < target &&
        !migration &&
        computerName &&
        state !== 'current' &&
        (queued === target ? (
          <span>{t('force.queued')}</span>
        ) : (
          <Popover open={confirmation === target} onOpenChange={showImpact}>
            <PopoverTrigger
              render={<Button size="xs" variant="ghost" disabled={progress === 'sending'} />}
            >
              {t('force.options')}
            </PopoverTrigger>
            <PopoverContent side="top" className="max-w-[min(21rem,90vw)] space-y-2">
              <PopoverTitle>{t('force.title', { name: computerName })}</PopoverTitle>
              <PopoverDescription>{t('force.safe')}</PopoverDescription>
              <div role="status" className="space-y-1 text-small">
                {work === 'loading' ? (
                  <span className="flex items-center gap-2">
                    <Spinner className="size-3" />
                    {t('force.checking')}
                  </span>
                ) : work === 'failed' ? (
                  <span className="text-destructive">{t('force.unknown')}</span>
                ) : (
                  <>
                    <p>
                      {t('force.impact', {
                        count: work.sessions.length,
                        terminals: work.terminals,
                      })}
                    </p>
                    <p className="text-muted-foreground">
                      {t('force.summary', {
                        auto: work.eligible,
                        manual: work.sessions.length - work.eligible,
                      })}
                    </p>
                    {work.sessions.length > 0 && (
                      <ul className="max-h-36 overflow-y-auto">
                        {work.sessions.map((item) => (
                          <li key={item.id} className="flex justify-between gap-2 py-0.5">
                            <span title={item.title} className="truncate">
                              {item.title}
                            </span>
                            <span className="shrink-0 text-muted-foreground">
                              {t(item.eligible ? 'force.resume' : 'force.review')}
                            </span>
                          </li>
                        ))}
                      </ul>
                    )}
                  </>
                )}
                {work !== 'loading' && (
                  <Button size="xs" variant="ghost" onClick={() => showImpact(true)}>
                    {t('force.refresh')}
                  </Button>
                )}
              </div>
              <p className="text-sm text-muted-foreground">
                {t('force.warning', { revision: target })}
              </p>
              <div className="flex flex-wrap justify-end gap-2">
                <Button size="sm" variant="outline" onClick={() => confirm(null)}>
                  {t('force.wait')}
                </Button>
                <Button
                  size="sm"
                  variant="destructive"
                  disabled={
                    !online ||
                    confirmation !== target ||
                    progress === 'sending' ||
                    (impact && work === 'loading')
                  }
                  onClick={() => {
                    confirm(null)
                    void run(true)
                  }}
                >
                  {t('force.now')}
                </Button>
              </div>
            </PopoverContent>
          </Popover>
        ))}
      {progress === 'error' && (
        <span role="alert" className="text-destructive">
          {t('force.failed')}
        </span>
      )}
    </div>
  )
}
