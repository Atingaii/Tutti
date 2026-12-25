// Workflow settings: whether agents may suggest a workflow, how many steps work at once,
// and which Claude Code and Codex agents Auto may pick for a step. All are the host's.

import { openMarketplace } from '@renderer/stores/view'
import { SetButton } from './controls'
import { ExecutionDefaults } from '../workflows/execution-options'
import { useTranslation } from 'react-i18next'
import { useHostScope } from '@renderer/stores/host-scope'
import { useHostWorkflows } from '@renderer/stores/workflows'
import type { GroupDef, RowDef } from './model'
import { EmptyRow, GroupNote } from './rows'
import { hasAutoSettingsChanges } from './workflow-data'
import {
  AgentsLoading,
  AutoModelPoolRow,
  AutoPickRow,
  CustomModelsManager,
  DefaultStepAgentChoice,
  ReadFailed,
  ResetAuto,
  StepLimitSelect,
  SuggestSwitch,
  WorkflowEnabledSwitch,
} from './workflow-rows'

/** The workflow group and the agents Auto can pick, for the workflow page. */
export function useWorkflowRows(): RowDef[] {
  const { t } = useTranslation('settings')
  const { hostId, useAgentsStore, useSettingsStore } = useHostScope()
  const enabled = useSettingsStore((s) => s.settings.workflow.enabled !== false)
  const { settings, loaded, error } = useHostWorkflows(hostId)
  const byId = useAgentsStore((s) => s.byId)
  const workflowGroup: GroupDef = {
    id: 'workflow',
    label: t('agents.workflow.group'),
    actions: enabled ? (
      <div className="flex flex-wrap gap-1">
        <SetButton
          variant="ghost"
          size="sm"
          onClick={() => openMarketplace({ hostId, tab: 'workflow' })}
        >
          {t('agents.workflow.browse')}
        </SetButton>
        <SetButton
          variant="ghost"
          size="sm"
          onClick={() => openMarketplace({ hostId, tab: 'installed', subtab: 'workflows' })}
        >
          {t('agents.workflow.installed')}
        </SetButton>
      </div>
    ) : undefined,
  }
  const autoGroup: GroupDef = {
    id: 'workflow-auto',
    label: t('agents.workflow.auto.group'),
    actions: hasAutoSettingsChanges(settings) ? <ResetAuto /> : undefined,
    note: (
      <>
        <GroupNote>{t('agents.workflow.auto.note')}</GroupNote>
        <GroupNote>{t('agents.workflow.auto.apiKeys')}</GroupNote>
      </>
    ),
  }
  const rows: RowDef[] = [
    {
      id: 'workflow-enabled',
      setting: 'agents.workflow-enabled',
      group: workflowGroup,
      render: () => <WorkflowEnabledSwitch label={t('agents.workflow.enabled.name')} />,
    },
  ]
  if (!enabled) return rows
  if (!settings && loaded && error) {
    rows.push({
      id: 'workflow-auto-state',
      setting: 'agents.workflow-auto',
      group: workflowGroup,
      layout: 'custom',
      render: () => <ReadFailed error={error} />,
    })
    return rows
  }
  rows.push(
    {
      id: 'workflow-suggest',
      setting: 'agents.workflow-suggest',
      group: workflowGroup,
      render: () => <SuggestSwitch />,
    },
    {
      id: 'workflow-steps',
      setting: 'agents.workflow-steps',
      group: workflowGroup,
      render: () => <StepLimitSelect label={t('agents.workflow.steps.name')} />,
    },

    {
      id: 'workflow-default-step-agent',
      setting: 'agents.workflow-default-step-agent',
      group: workflowGroup,
      render: () => <DefaultStepAgentChoice label={t('agents.workflow.defaultStepAgent.name')} />,
    },
    {
      id: 'workflow-custom-models',
      setting: 'agents.workflow-custom-models',
      group: workflowGroup,
      layout: 'block',
      render: (text) => <CustomModelsManager text={text} />,
    },
  )
  if (settings?.execution)
    rows.push({
      id: 'workflow-execution',
      setting: 'agents.workflow-steps',
      item: {
        name: t('agents.workflow.execution.name'),
        description: t('agents.workflow.execution.description'),
      },
      group: workflowGroup,
      layout: 'block',
      render: () => <ExecutionDefaults />,
    })
  if (!settings) {
    rows.push({
      id: 'workflow-auto-state',
      setting: 'agents.workflow-auto',
      group: autoGroup,
      layout: 'custom',
      render: () => <AgentsLoading />,
    })
    return rows
  }
  if (settings.agents.length === 0) {
    rows.push({
      id: 'workflow-auto-none',
      setting: 'agents.workflow-auto',
      group: autoGroup,
      layout: 'custom',
      render: () => (
        <EmptyRow
          title={t('agents.workflow.auto.noneTitle')}
          hint={t('agents.workflow.auto.noneHint')}
        />
      ),
    })
    return rows
  }
  rows.push({
    id: 'workflow-auto-pool',
    setting: 'agents.workflow-auto',
    item: {
      name: t('agents.workflow.auto.pool.name'),
      description: t('agents.workflow.auto.pool.description'),
      keywords: t('agents.workflow.auto.pool.keywords'),
    },
    group: autoGroup,
    layout: 'custom',
    render: () => <AutoModelPoolRow pool={settings.autoModelPool ?? null} />,
  })
  for (const agent of settings.agents) {
    const status = byId[agent.agentId]
    const name = status?.name ?? agent.agentId
    rows.push({
      id: `workflow-auto:${agent.agentId}`,
      setting: 'agents.workflow-auto',
      item: {
        name: t('agents.workflow.auto.rowName', { agent: name }),
        ...(status?.account?.label ? { description: status.account.label } : {}),
        keywords: name,
      },
      group: autoGroup,
      layout: 'custom',
      render: () => (
        <AutoPickRow
          agentId={agent.agentId}
          name={name}
          account={status?.account?.kind === 'none' ? null : (status?.account ?? null)}
          allowed={agent.allowed}
          byDefault={agent.byDefault}
          pool={settings.autoModelPool ?? null}
        />
      ),
    })
  }
  return rows
}
