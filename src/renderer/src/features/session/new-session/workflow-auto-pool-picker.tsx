import { decodeProviderModelChoice } from '@shared/agent-providers'
import { useEffect, useMemo, useState } from 'react'
import {
  ArrowUp01Icon,
  ArrowDown01Icon,
  Alert02Icon,
  Cancel01Icon,
  RotateLeft01Icon,
  SparklesIcon,
  Tick02Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { AgentId } from '@shared/thread'
import {
  isInAutoModelPool,
  normalizeAutoModelPool,
  type AutoModelCandidate,
  type StepPick,
  type Workflow,
} from '@shared/workflow'
import { AgentMark } from '@renderer/components/agents/agent-mark'
import { Glyph } from '@renderer/features/shell/glyph'
import { cn } from '@renderer/lib/utils'
import { agentName } from '@renderer/stores/agents'
import { readFirstOptions } from './prepared'
import {
  computeAutoPoolPreflight,
  useAutoPoolCatalog,
  type PoolCandidateStatus,
} from './workflow-auto-pool'

/**
 * Reusable `(Agent, Model)` multi-select candidate pool editor used across Settings,
 * New Session launch, Suggestion cards, and Task blocked-state recovery.
 */
export function AutoModelPoolPicker({
  hostId,
  value,
  onChange,
  inherited,
  workflow,
  workflowPins,
  draftPins,
  disabled = false,
  compact = false,
}: {
  hostId: string | null
  value: AutoModelCandidate[] | null
  onChange: (next: AutoModelCandidate[] | null) => void
  inherited?: {
    pool: AutoModelCandidate[] | null
    isOverridden: boolean
    onReset: () => void
  }
  workflow?: Workflow | null
  workflowPins?: Record<string, StepPick>
  draftPins?: Record<string, StepPick>
  disabled?: boolean
  compact?: boolean
}) {
  const { t } = useTranslation(['session', 'common'])
  const { t: tx } = useTranslation('tasks')
  const { catalog, statusOf, modelLabel } = useAutoPoolCatalog(hostId)

  // Ensure discovered model lists are loaded for enabled step agents when the picker is shown.
  useEffect(() => {
    for (const item of catalog) {
      if (!item.disabled && !item.removed) void readFirstOptions(hostId, item.agentId)
    }
  }, [hostId, catalog])

  const preflight = useMemo(
    () =>
      computeAutoPoolPreflight({
        pool: value,
        statusOf,
        workflow,
        workflowPins,
        draftPins,
      }),
    [value, statusOf, workflow, workflowPins, draftPins],
  )

  const restricted = value !== null
  const currentList = useMemo(() => value ?? [], [value])

  const [query, setQuery] = useState('')
  const [selectedOnly, setSelectedOnly] = useState(false)
  const [collapsed, setCollapsed] = useState<ReadonlySet<AgentId>>(new Set())
  const needle = query.trim().toLowerCase()
  const groups = useMemo(
    () =>
      catalog.flatMap((agent) => {
        if (!needle && !selectedOnly) return [agent]
        const models = agent.models.filter(
          (model) =>
            (!selectedOnly || isInAutoModelPool(currentList, agent.agentId, model.value)) &&
            (!needle ||
              [agent.name, model.name, model.value].some((s) => s.toLowerCase().includes(needle))),
        )
        return models.length ? [{ ...agent, models }] : []
      }),
    [catalog, needle, selectedOnly, currentList],
  )

  const toggleCandidate = (agentId: AgentId, model: string) => {
    if (disabled) return
    const exists = isInAutoModelPool(currentList, agentId, model)
    const next = exists
      ? currentList.filter((item) => !(item.agentId === agentId && item.model === model))
      : [...currentList, { agentId, model }]
    onChange(normalizeAutoModelPool(next) ?? [])
  }

  const removeCandidate = (agentId: AgentId, model: string) => {
    if (disabled || value === null) return
    onChange(value.filter((item) => !(item.agentId === agentId && item.model === model)))
  }

  const switchMode = (nextRestricted: boolean) => {
    if (disabled) return
    if (!nextRestricted) {
      onChange(null)
      return
    }
    if (value !== null) return
    if (inherited?.pool && inherited.pool.length > 0) {
      onChange(inherited.pool.map((c) => ({ ...c })))
      return
    }
    onChange([])
  }

  const issueLabel = (status: Exclude<PoolCandidateStatus, 'ok'>): string => {
    switch (status) {
      case 'disabled':
        return t('workflow.autoPool.issue.disabled')
      case 'removed':
        return t('workflow.autoPool.issue.removed')
      case 'not_allowed':
        return t('workflow.autoPool.issue.notAllowed')
      case 'model_missing':
        return t('workflow.autoPool.issue.modelMissing')
    }
  }

  return (
    <div className={cn('flex min-w-0 flex-col gap-2.5', compact && 'gap-2')}>
      {/* Inheritance status + reset bar for task-level override surfaces */}
      {inherited && (
        <div className="flex items-center justify-between gap-2 text-small">
          <span className="truncate text-tertiary">
            {inherited.isOverridden
              ? t('workflow.autoPool.overrideBadge')
              : t('workflow.autoPool.inheritBadge')}
          </span>
          {inherited.isOverridden && (
            <button
              type="button"
              disabled={disabled}
              onClick={inherited.onReset}
              className="inline-flex shrink-0 items-center gap-1 text-small font-medium text-link hover:underline disabled:opacity-50"
            >
              <Glyph icon={RotateLeft01Icon} size={11} />
              <span>{t('workflow.autoPool.resetToSettings')}</span>
            </button>
          )}
        </div>
      )}

      {/* Unrestricted vs Restricted candidate pool toggle */}
      <div
        role="radiogroup"
        aria-label={t('workflow.autoPool.modeLabel')}
        className="grid grid-cols-2 gap-1 rounded-[9px] bg-subtle p-0.5 shadow-[inset_0_0_0_0.5px_var(--border-subtle)]"
      >
        <button
          type="button"
          role="radio"
          aria-checked={!restricted}
          disabled={disabled}
          onClick={() => switchMode(false)}
          className={cn(
            'inline-flex h-7 items-center justify-center gap-1.5 rounded-[7px] px-2 text-small font-medium transition-colors disabled:opacity-50',
            !restricted ? 'bg-surface text-primary shadow-xs' : 'text-tertiary hover:text-primary',
          )}
        >
          <Glyph icon={SparklesIcon} size={11} />
          <span className="truncate">{t('workflow.autoPool.modeAll')}</span>
        </button>
        <button
          type="button"
          role="radio"
          aria-checked={restricted}
          disabled={disabled}
          onClick={() => switchMode(true)}
          className={cn(
            'inline-flex h-7 items-center justify-center gap-1.5 rounded-[7px] px-2 text-small font-medium transition-colors disabled:opacity-50',
            restricted ? 'bg-surface text-primary shadow-xs' : 'text-tertiary hover:text-primary',
          )}
        >
          <span className="truncate">
            {restricted
              ? t('workflow.autoPool.modePoolCount', { count: currentList.length })
              : t('workflow.autoPool.modePool')}
          </span>
        </button>
      </div>

      {!restricted ? (
        <p className="text-small leading-relaxed text-secondary">
          {t('workflow.autoPool.allHint')}
        </p>
      ) : (
        <>
          {/* Selected candidate chips (including unavailable ones so users can inspect/remove) */}
          {currentList.length > 0 && (
            <div className="flex flex-wrap gap-1.5">
              {currentList.map((candidate, index) => {
                const efforts =
                  catalog
                    .find((a) => a.agentId === candidate.agentId)
                    ?.models.find((m) => m.value === candidate.model)?.efforts ?? []
                const move = (offset: number) => {
                  const next = [...currentList]
                  next.splice(index, 1)
                  next.splice(index + offset, 0, candidate)
                  onChange(next)
                }
                const status = statusOf(candidate)
                const isIssue = status !== 'ok'
                return (
                  <span
                    key={candidate.agentId + ':' + candidate.model}
                    className={cn(
                      'inline-flex max-w-full items-center gap-1 rounded-full px-2 py-0.5 text-small',
                      isIssue
                        ? 'bg-(--warning-tint) text-warning'
                        : 'bg-subtle text-primary shadow-[inset_0_0_0_0.5px_var(--border-subtle)]',
                    )}
                    title={
                      isIssue
                        ? issueLabel(status)
                        : `${agentName(candidate.agentId, hostId)} · ${candidate.model}`
                    }
                  >
                    <AgentMark agent={candidate.agentId} size={11} hostId={hostId} />
                    <span className="max-w-32 truncate font-medium">
                      {modelLabel(candidate.agentId, candidate.model)}
                    </span>
                    {(efforts.length > 0 || candidate.effort) && (
                      <select
                        disabled={disabled}
                        className="max-w-24 rounded-md bg-surface px-1 text-small text-primary"
                        aria-label={tx('execution.effort')}
                        value={candidate.effort ?? ''}
                        onChange={(e) =>
                          onChange(
                            currentList.map((item, i) =>
                              i === index
                                ? {
                                    agentId: item.agentId,
                                    model: item.model,
                                    ...(e.target.value ? { effort: e.target.value } : {}),
                                  }
                                : item,
                            ),
                          )
                        }
                      >
                        <option value="">{tx('execution.auto')}</option>
                        {[
                          ...new Set([...efforts, ...(candidate.effort ? [candidate.effort] : [])]),
                        ].map((v) => (
                          <option key={v}>{v}</option>
                        ))}
                      </select>
                    )}
                    {currentList.length > 1 &&
                      [-1, 1].map((d) => (
                        <button
                          key={d}
                          type="button"
                          aria-label={tx(d < 0 ? 'execution.up' : 'execution.down')}
                          disabled={disabled || index + d < 0 || index + d >= currentList.length}
                          className="rounded-md p-0.5 hover:bg-hover disabled:opacity-40"
                          onClick={() => move(d)}
                        >
                          <Glyph icon={d < 0 ? ArrowUp01Icon : ArrowDown01Icon} size={12} />
                        </button>
                      ))}
                    {isIssue && (
                      <span className="shrink-0 text-[10.5px] opacity-90">
                        ({issueLabel(status)})
                      </span>
                    )}
                    <button
                      type="button"
                      disabled={disabled}
                      aria-label={t('workflow.autoPool.removeCandidate', {
                        agent: agentName(candidate.agentId, hostId),
                        model: modelLabel(candidate.agentId, candidate.model),
                      })}
                      onClick={() => removeCandidate(candidate.agentId, candidate.model)}
                      className="ml-0.5 inline-flex size-3.5 shrink-0 items-center justify-center rounded-full hover:bg-hover disabled:opacity-50"
                    >
                      <Glyph icon={Cancel01Icon} size={9} />
                    </button>
                  </span>
                )
              })}
            </div>
          )}

          {/* Diagnostics: empty / all unavailable / pin or review conflicts */}
          {(currentList.length === 0 || preflight.usableCount === 0) && (
            <div className="flex items-start gap-2 rounded-lg bg-(--warning-tint) px-2.5 py-2 text-small text-warning">
              <Glyph icon={Alert02Icon} size={13} className="mt-0.5 shrink-0" />
              <span>
                {currentList.length === 0
                  ? t('workflow.autoPool.emptyWarning')
                  : t('workflow.autoPool.noneUsableWarning')}
              </span>
            </div>
          )}

          {preflight.pinConflicts.length > 0 && (
            <div className="flex items-start gap-2 rounded-lg bg-(--warning-tint) px-2.5 py-2 text-small text-warning">
              <Glyph icon={Alert02Icon} size={13} className="mt-0.5 shrink-0" />
              <span>
                {t('workflow.autoPool.pinConflictWarning', {
                  steps: preflight.pinConflicts.map((c) => c.stepName).join(', '),
                })}
              </span>
            </div>
          )}

          {preflight.reviewConflict && (
            <div className="flex items-start gap-2 rounded-lg bg-(--warning-tint) px-2.5 py-2 text-small text-warning">
              <Glyph icon={Alert02Icon} size={13} className="mt-0.5 shrink-0" />
              <span>{t('workflow.autoPool.reviewConflictWarning')}</span>
            </div>
          )}

          <div className="flex items-center gap-2">
            <input
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              aria-label={t('workflow.autoPool.search')}
              placeholder={t('workflow.autoPool.search')}
              className="min-w-0 flex-1 rounded-lg bg-subtle px-2 py-1 text-small focus-visible:outline-ring"
            />
            <button
              type="button"
              aria-pressed={selectedOnly}
              onClick={() => setSelectedOnly((v) => !v)}
              className="shrink-0 rounded-lg px-2 py-1 text-small text-secondary hover:bg-hover aria-pressed:bg-subtle aria-pressed:text-primary"
            >
              {t('workflow.autoPool.selectedOnly')}
            </button>
          </div>
          <div
            className={cn(
              'flex flex-col gap-2 overflow-y-auto pr-0.5',
              compact ? 'max-h-56' : 'max-h-72',
            )}
          >
            {groups.length === 0 ? (
              <p className="text-small text-tertiary">
                {needle || selectedOnly
                  ? t('workflow.autoPool.noResults')
                  : t('workflow.autoPool.noAgents')}
              </p>
            ) : (
              groups.map((agent) => {
                const expanded = !!needle || !collapsed.has(agent.agentId)
                const blockedByPerm = !agent.allowed
                return (
                  <div
                    key={agent.agentId}
                    className="flex flex-col gap-1 rounded-xl bg-subtle/60 p-2 shadow-[inset_0_0_0_0.5px_var(--border-subtle)]"
                  >
                    <button
                      type="button"
                      aria-expanded={expanded}
                      disabled={!!needle}
                      onClick={() =>
                        setCollapsed((prev) => {
                          const next = new Set(prev)
                          if (!next.delete(agent.agentId)) next.add(agent.agentId)
                          return next
                        })
                      }
                      className="flex items-center justify-between gap-2 rounded-md hover:bg-hover"
                    >
                      <span className="flex min-w-0 items-center gap-1.5 text-small font-medium text-primary">
                        <AgentMark agent={agent.agentId} size={13} hostId={hostId} />
                        <span className="truncate">{agent.name}</span>
                      </span>
                      {blockedByPerm && (
                        <span className="shrink-0 rounded-full bg-(--warning-tint) px-1.5 py-0.5 text-[10.5px] text-warning">
                          {t('workflow.autoPool.issue.notAllowed')}
                        </span>
                      )}
                      {!needle && (
                        <Glyph
                          icon={ArrowDown01Icon}
                          size={12}
                          className={expanded ? 'ml-auto' : 'ml-auto -rotate-90'}
                        />
                      )}
                    </button>
                    {!expanded ? null : agent.models.length === 0 ? (
                      <p className="px-1 text-small text-tertiary">
                        {agent.reading
                          ? t('workflow.autoPool.readingModels')
                          : t('workflow.autoPool.noModelsForAgent')}
                      </p>
                    ) : (
                      <div className="flex flex-col gap-0.5">
                        {agent.models.map((model) => {
                          const checked = isInAutoModelPool(currentList, agent.agentId, model.value)
                          const itemDisabled = disabled || (blockedByPerm && !checked)
                          return (
                            <button
                              key={model.value}
                              type="button"
                              role="checkbox"
                              aria-checked={checked}
                              disabled={itemDisabled}
                              onClick={() => toggleCandidate(agent.agentId, model.value)}
                              className={cn(
                                'flex min-h-7 w-full items-center gap-2 rounded-lg px-2 py-1 text-left text-small transition-colors',
                                checked
                                  ? 'bg-surface text-primary shadow-2xs'
                                  : 'text-secondary hover:bg-hover hover:text-primary',
                                itemDisabled && 'cursor-not-allowed opacity-50',
                              )}
                            >
                              <span
                                className={cn(
                                  'grid size-3.5 shrink-0 place-items-center rounded-[4px] border transition-colors',
                                  checked
                                    ? 'border-(--control-on) bg-control-on text-switch-thumb'
                                    : 'border-(--border-strong) bg-surface',
                                )}
                              >
                                {checked && <Glyph icon={Tick02Icon} size={10} />}
                              </span>
                              <span className="min-w-0 flex-1 truncate">
                                <span className={cn(model.custom && 'font-mono text-code')}>
                                  {model.name}
                                </span>
                                {model.name !== model.value &&
                                  !decodeProviderModelChoice(model.value) && (
                                    <span className="ml-1.5 font-mono text-[11px] text-tertiary">
                                      {model.value}
                                    </span>
                                  )}
                              </span>
                              {model.custom && (
                                <span className="shrink-0 rounded bg-subtle px-1 py-0.5 text-[10px] text-tertiary">
                                  {t('workflow.autoPool.customBadge')}
                                </span>
                              )}
                            </button>
                          )
                        })}
                      </div>
                    )}
                  </div>
                )
              })
            )}
          </div>
        </>
      )}
    </div>
  )
}
