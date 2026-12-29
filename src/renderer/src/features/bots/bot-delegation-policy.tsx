import { useEffect, useId, useRef, useState, type FormEvent } from 'react'
import { useTranslation } from 'react-i18next'
import { harnessOf } from '@shared/agents'
import {
  DELEGATION_LIMITS,
  delegationKey,
  isDelegationPolicy,
  type BotDelegationPolicy,
} from '@shared/bot-delegation'
import { normalizeBotProjectPath, type BotTargetRef } from '@shared/bots'
import { TIME_LIMITS } from '@shared/routines'
import { Button } from '@renderer/components/ui/button'
import { Checkbox } from '@renderer/components/ui/checkbox'
import { Input } from '@renderer/components/ui/input'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@renderer/components/ui/select'
import { Textarea } from '@renderer/components/ui/textarea'
import { AgentModelPicker } from '@renderer/features/agents/agent-model-picker'
import { minutesLabel } from '@renderer/features/routines/model'
import { hostAt } from '@renderer/lib/host'
import { useBotAgentChoices } from './bot-page-model'

const LIMIT_FIELDS = [
  ['maxRoles', DELEGATION_LIMITS.roles],
  ['maxConcurrent', DELEGATION_LIMITS.concurrent],
  ['maxDaily', DELEGATION_LIMITS.daily],
] as const

export function BotDelegationPolicyForm({
  botId,
  home,
  policy,
  initialModel,
  botModels,
  disabled,
  onCancel,
  onSave,
}: {
  botId: string
  home: string | null
  policy: BotDelegationPolicy | null
  initialModel?: Pick<BotDelegationPolicy, 'agentId' | 'model'>
  botModels: boolean
  disabled: boolean
  onCancel?: () => void
  onSave: (policy: BotDelegationPolicy) => void
}) {
  const { t } = useTranslation('bots', { keyPrefix: 'delegation' })
  const available = useBotAgentChoices(home)
  const agents = botModels
    ? available
    : available.filter((agent) => harnessOf(agent.id) === 'codex')
  const [engine, setEngine] = useState(initialModel)
  const [pickerOpen, setPickerOpen] = useState(false)
  const picker = useRef<HTMLDivElement>(null)
  const [categoryLines, setCategoryLines] = useState(policy?.categories.join('\n') ?? '')
  const [projects, setProjects] = useState(policy?.projects ?? [])
  const [tools, setTools] = useState<BotDelegationPolicy['tools']>(policy?.tools ?? 'none')
  const [limits, setLimits] = useState(() => ({
    maxRoles: policy?.maxRoles.toString() ?? '1',
    maxConcurrent: policy?.maxConcurrent.toString() ?? '1',
    maxDaily: policy?.maxDaily.toString() ?? '3',
  }))
  const [timeLimitMinutes, setTimeLimitMinutes] = useState(policy?.timeLimitMinutes ?? 30)
  const [projectLoad, setProjectLoad] = useState<
    'loading' | 'error' | Awaited<ReturnType<typeof loadProjects>>
  >('loading')
  const [reload, setReload] = useState(0)
  const prefix = useId()

  useEffect(() => {
    let live = true
    void loadProjects(home, botId).then(
      (result) => {
        if (live) setProjectLoad(result)
      },
      () => {
        if (live) setProjectLoad('error')
      },
    )
    return () => {
      live = false
    }
  }, [botId, home, reload])

  const selectedAgent = engine?.agentId ?? agents[0]?.id
  const hasModel =
    engine && (botModels || !!engine.model) && agents.some((a) => a.id === engine.agentId)
  const categories = categoryLines
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean)
  const invalidCategories =
    categories.length > DELEGATION_LIMITS.categories ||
    categories.some((line) => line.length > DELEGATION_LIMITS.categoryChars) ||
    new Set(categories.map(delegationKey)).size !== categories.length
  const options = Array.isArray(projectLoad) ? projectLoad : []
  const missing = projects.filter((project) => !options.some((option) => option.matches(project)))
  const next = {
    categories,
    projects: options.filter((option) => projects.some(option.matches)).map((option) => option.ref),
    tools,
    agentId: selectedAgent,
    model: engine?.model,
    maxRoles: Number(limits.maxRoles),
    maxConcurrent: Number(limits.maxConcurrent),
    maxDaily: Number(limits.maxDaily),
    timeLimitMinutes,
  }
  const canSave =
    !disabled &&
    hasModel &&
    Array.isArray(projectLoad) &&
    missing.length === 0 &&
    isDelegationPolicy(next)

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (canSave) onSave(next)
  }

  return (
    <form className="grid gap-4" onSubmit={submit}>
      <fieldset disabled={disabled} className="grid min-w-0 gap-4" inert={disabled}>
        <div className="grid gap-1.5">
          <label className="text-control font-medium" htmlFor={`${prefix}-categories`}>
            {t('categories')}
          </label>
          <p id={`${prefix}-categories-hint`} className="text-small text-muted-foreground">
            {t('categoriesHint')}
          </p>
          <Textarea
            id={`${prefix}-categories`}
            aria-describedby={`${prefix}-categories-hint${invalidCategories ? ` ${prefix}-categories-error` : ''}`}
            aria-invalid={invalidCategories}
            required
            rows={2}
            placeholder={t('categoriesExample')}
            value={categoryLines}
            onChange={(event) => setCategoryLines(event.currentTarget.value)}
          />
          {invalidCategories && (
            <p id={`${prefix}-categories-error`} className="text-small text-destructive">
              {t('categoriesError', {
                count: DELEGATION_LIMITS.categories,
                chars: DELEGATION_LIMITS.categoryChars,
              })}
            </p>
          )}
        </div>

        <fieldset className="grid min-w-0 gap-1.5">
          <legend className="pb-1 text-control font-medium">{t('projects')}</legend>
          {projectLoad === 'loading' && (
            <p role="status" className="text-small text-muted-foreground">
              {t('loadingProjects')}
            </p>
          )}
          {projectLoad === 'error' && (
            <div className="flex flex-wrap items-center gap-2 text-small">
              <p role="alert" className="text-destructive">
                {t('projectsError')}
              </p>
              <Button
                type="button"
                size="sm"
                variant="outline"
                onClick={() => {
                  setProjectLoad('loading')
                  setReload(reload + 1)
                }}
              >
                {t('retryProjects')}
              </Button>
            </div>
          )}
          {Array.isArray(projectLoad) && options.length === 0 && (
            <p className="text-small text-muted-foreground">{t('noProjects')}</p>
          )}
          {options.length > 0 && (
            <div className="max-h-44 overflow-y-auto rounded-lg border border-border px-3 py-1">
              {options.map(({ ref, key, computer, matches }) => {
                const checked = projects.some(matches)
                return (
                  <label
                    className="flex min-w-0 cursor-pointer items-center gap-2.5 py-1.5 text-small"
                    key={key}
                  >
                    <Checkbox
                      checked={checked}
                      disabled={!checked && projects.length >= DELEGATION_LIMITS.projects}
                      onCheckedChange={(on) =>
                        setProjects((current) =>
                          on ? [...current, ref] : current.filter((project) => !matches(project)),
                        )
                      }
                    />
                    <span className="min-w-0 flex-1 break-words" title={ref.projectPath}>
                      {ref.projectName}
                    </span>
                    <span className="min-w-0 break-words text-muted-foreground">{computer}</span>
                  </label>
                )
              })}
            </div>
          )}
          {Array.isArray(projectLoad) &&
            missing.map((project) => (
              <div
                key={JSON.stringify([project.hostId, project.projectPath])}
                className="flex flex-wrap items-center gap-2 text-small"
              >
                <span className="break-all text-destructive">
                  {t('projectUnavailable', { name: project.projectName ?? project.projectPath })}
                </span>
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  onClick={() =>
                    setProjects((current) => current.filter((entry) => entry !== project))
                  }
                >
                  {t('removeProject', { name: project.projectName ?? project.projectPath })}
                </Button>
              </div>
            ))}
        </fieldset>

        <div className="flex flex-wrap gap-x-5 gap-y-3">
          <div className="grid min-w-0 flex-1 basis-48 grid-cols-1 content-start gap-1.5">
            <span id={`${prefix}-model`} className="text-control font-medium">
              {t('model')}
            </span>
            <div ref={picker} role="group" aria-labelledby={`${prefix}-model`}>
              {agents.length > 0 && selectedAgent && (
                <AgentModelPicker
                  surface="bot"
                  hostId={home}
                  agentId={selectedAgent}
                  agents={agents}
                  botChoice={{ agentId: selectedAgent, model: engine?.model ?? null }}
                  owner={t('specialists')}
                  open={pickerOpen && !disabled}
                  onOpenChange={setPickerOpen}
                  closeOnSelect={false}
                  onBotChange={(choice) => {
                    if (!botModels && !choice.model) return
                    setEngine({ agentId: choice.agentId, model: choice.model })
                    setPickerOpen(false)
                    picker.current?.querySelector('button')?.focus({ preventScroll: true })
                  }}
                  side="bottom"
                  align="start"
                  className="kbs-agent-field [&_.ui-mdpc__trigger]:max-w-full"
                />
              )}
              {agents.length === 0 && (
                <p className="text-small text-muted-foreground">{t('noAgent')}</p>
              )}
              {agents.length > 0 && !hasModel && (
                <p className="mt-1.5 text-small text-muted-foreground">{t('chooseModel')}</p>
              )}
            </div>
          </div>
          <div className="grid min-w-0 flex-1 basis-48 grid-cols-1 content-start gap-1.5">
            <label className="text-control font-medium" htmlFor={`${prefix}-tools`}>
              {t('tools')}
            </label>
            <Select
              value={tools}
              onValueChange={(next) => {
                if (next) setTools(next)
              }}
            >
              <SelectTrigger id={`${prefix}-tools`} size="sm" className="max-w-full">
                <SelectValue className="min-w-0">
                  {t(tools === 'none' ? 'noTools' : 'artifactOnly')}
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="none">{t('noTools')}</SelectItem>
                <SelectItem value="create_artifact">{t('artifactOnly')}</SelectItem>
              </SelectContent>
            </Select>
          </div>
        </div>

        <fieldset className="grid min-w-0 gap-2">
          <legend className="pb-1 text-control font-medium">{t('limits')}</legend>
          <p className="text-small text-muted-foreground">{t('limitsHint')}</p>
          <div className="grid grid-cols-2 gap-x-3 gap-y-2">
            {LIMIT_FIELDS.map(([field, max]) => (
              <label className="grid min-w-0 content-start gap-1.5 text-small" key={field}>
                <span>{t(field)}</span>
                <Input
                  type="number"
                  className="h-control-sm"
                  required
                  min={1}
                  max={max}
                  step={1}
                  value={limits[field]}
                  onChange={(event) => setLimits({ ...limits, [field]: event.currentTarget.value })}
                />
              </label>
            ))}
            <div className="grid min-w-0 content-start gap-1.5 text-small">
              <label htmlFor={`${prefix}-duration`}>{t('duration')}</label>
              <Select
                value={timeLimitMinutes}
                onValueChange={(next) => {
                  if (next) setTimeLimitMinutes(next)
                }}
              >
                <SelectTrigger id={`${prefix}-duration`} size="sm" className="w-full">
                  <SelectValue>{minutesLabel(timeLimitMinutes)}</SelectValue>
                </SelectTrigger>
                <SelectContent>
                  {TIME_LIMITS.map((minutes) => (
                    <SelectItem key={minutes} value={minutes}>
                      {minutesLabel(minutes)}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          </div>
        </fieldset>
      </fieldset>
      <div className="flex flex-wrap justify-end gap-2">
        <Button type="button" size="sm" variant="ghost" disabled={!onCancel} onClick={onCancel}>
          {t('cancel')}
        </Button>
        <Button type="submit" size="sm" disabled={!canSave}>
          {t('save')}
        </Button>
      </div>
    </form>
  )
}

async function loadProjects(home: string | null, botId: string) {
  const { targets } = await hostAt(home, 'bots.listTargets', { botId })
  return targets.flatMap((target) =>
    target.projects.map((project) => {
      const path = normalizeBotProjectPath(project.path, target.platform)
      return {
        key: JSON.stringify([target.hostId, path]),
        computer: target.name,
        ref: { hostId: target.hostId, projectPath: project.path, projectName: project.name },
        matches: (ref: BotTargetRef) =>
          ref.hostId === target.hostId &&
          normalizeBotProjectPath(ref.projectPath, target.platform) === path,
      }
    }),
  )
}
