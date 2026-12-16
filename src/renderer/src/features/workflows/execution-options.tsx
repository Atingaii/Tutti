import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { MAX_TASK_STEPS, WORKING_STEP_LIMITS, type WorkflowExecution } from '@shared/workflow'
import { useHostScope } from '@renderer/stores/host-scope'
import { useHostWorkflows } from '@renderer/stores/workflows'
import { useTasksStore } from '@renderer/stores/tasks'
import { host, errorMessage } from '@renderer/lib/host'
import { changeWorkflowSettings } from '../settings/workflow-data'

const waits = ['normal', 'quiet', 'independent'] as const

export function ExecutionOptions({
  value,
  defaults = {},
  onChange,
  withOrigin = true,
  disabled = false,
  locked = false,
}: {
  value: WorkflowExecution
  defaults?: WorkflowExecution
  onChange: (value: WorkflowExecution) => void
  withOrigin?: boolean
  disabled?: boolean
  locked?: boolean
}) {
  const { t } = useTranslation('tasks')
  const effective = { ...defaults, ...value }
  const select =
    'min-w-0 max-w-full rounded-lg bg-subtle px-2 py-1 text-small text-primary focus-visible:ring-2 focus-visible:ring-(--focus) disabled:opacity-50'
  const row = 'flex flex-wrap items-center justify-between gap-2 text-small text-secondary'
  const update = (key: keyof WorkflowExecution, next: string) => {
    const draft = { ...value }
    if (!next) delete draft[key]
    else if (key === 'priority') draft.priority = next === 'priority'
    else if (key === 'concurrency') draft.concurrency = Number(next)
    else if (key === 'wait') draft.wait = next as WorkflowExecution['wait']
    else draft.onLimit = next as WorkflowExecution['onLimit']
    onChange(draft)
  }
  return (
    <details className="w-full min-w-0 rounded-xl bg-surface text-meta shadow-(--thread-card-shadow)">
      <summary className="cursor-pointer rounded-xl px-3 py-2 text-balance text-primary hover:bg-hover focus-visible:ring-2 focus-visible:ring-(--focus)">
        {t('execution.settings')}
        <span className="ml-2 text-small text-tertiary">
          {t('execution.cap', { count: effective.concurrency ?? MAX_TASK_STEPS })}
          {withOrigin &&
            effective.wait &&
            effective.wait !== 'normal' &&
            ' · ' + t(`execution.${effective.wait}`)}
          {!locked && effective.priority && (
            <span className="whitespace-nowrap"> · {t('execution.priority')}</span>
          )}
        </span>
      </summary>
      <fieldset disabled={disabled} className="flex min-w-0 flex-col gap-3 px-3 pt-1 pb-3">
        <label className={row}>
          {t('execution.parallel')}
          <select
            className={select}
            value={value.concurrency ?? ''}
            onChange={(e) => update('concurrency', e.target.value)}
          >
            <option value="">
              {t('execution.inherit')} · {defaults.concurrency ?? MAX_TASK_STEPS}
            </option>
            {WORKING_STEP_LIMITS.map((n) => (
              <option key={n}>{n}</option>
            ))}
          </select>
        </label>
        {withOrigin && (
          <label className={row}>
            {t('execution.wait')}
            <select
              className={select}
              value={value.wait ?? ''}
              onChange={(e) => update('wait', e.target.value)}
            >
              <option value="">
                {t('execution.inherit')} · {t(`execution.${defaults.wait ?? 'normal'}`)}
              </option>
              {waits.map((s) => (
                <option key={s} value={s}>
                  {t(`execution.${s}`)}
                </option>
              ))}
            </select>
          </label>
        )}
        {withOrigin && effective.wait === 'quiet' && (
          <p className="text-small text-tertiary">{t('execution.quietNote')}</p>
        )}
        {locked ? (
          <p className="text-small text-tertiary">{t('execution.locked')}</p>
        ) : (
          <>
            <label className={row}>
              {t('execution.route')}
              <select
                className={select}
                value={value.priority === undefined ? '' : value.priority ? 'priority' : 'normal'}
                onChange={(e) => update('priority', e.target.value)}
              >
                <option value="">
                  {t('execution.inherit')} ·{' '}
                  {t(defaults.priority ? 'execution.priority' : 'execution.standard')}
                </option>
                <option value="normal">{t('execution.standard')}</option>
                <option value="priority">{t('execution.priority')}</option>
              </select>
            </label>
            <label className={row}>
              {t('execution.limit')}
              <select
                className={select}
                value={value.onLimit ?? ''}
                onChange={(e) => update('onLimit', e.target.value)}
              >
                <option value="">
                  {t('execution.inherit')} ·{' '}
                  {t(defaults.onLimit === 'next' ? 'execution.next' : 'execution.hold')}
                </option>
                <option value="hold">{t('execution.hold')}</option>
                <option value="next">{t('execution.next')}</option>
              </select>
            </label>
            {(effective.priority || effective.onLimit === 'next') && (
              <p className="text-small text-tertiary">{t('execution.allow')}</p>
            )}
          </>
        )}
      </fieldset>
    </details>
  )
}

export function ExecutionDefaults() {
  const scope = useHostScope()
  const { settings } = useHostWorkflows(scope.hostId)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  if (!settings?.execution) return null
  return (
    <div className="px-3 py-2">
      <ExecutionOptions
        value={settings.execution}
        disabled={busy}
        onChange={(execution) => {
          setBusy(true)
          setError('')
          void changeWorkflowSettings(scope, { execution })
            .catch((e) => setError(errorMessage(e)))
            .finally(() => setBusy(false))
        }}
      />
      {error && (
        <p role="alert" className="text-small text-danger">
          {error}
        </p>
      )}
    </div>
  )
}

export function OriginWait({ taskId }: { taskId: string }) {
  const { t: tx } = useTranslation('tasks')
  const wait = useTasksStore((s) => {
    const task = s.summaries[taskId]
    return task?.status === 'running' ? task.execution?.wait : null
  })
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  return (
    <>
      {' '}
      {wait && wait !== 'normal' && (
        <div className="flex items-center justify-between gap-2 text-small text-secondary">
          <span>{tx(wait === 'quiet' ? 'execution.waiting' : 'execution.cardOnly')}</span>
          <button
            type="button"
            className="shrink-0 text-link hover:underline disabled:opacity-50"
            disabled={busy}
            onClick={() => {
              setBusy(true)
              setError('')
              void host('tasks.releaseOrigin', { taskId })
                .then((view) => {
                  const store = useTasksStore.getState()
                  store.receive(view, store.hosts[taskId] ?? null)
                })
                .catch((e) => setError(errorMessage(e)))
                .finally(() => setBusy(false))
            }}
          >
            {tx('execution.release')}
          </button>
        </div>
      )}
      {error && (
        <p role="alert" className="text-danger">
          {error}
        </p>
      )}
    </>
  )
}
