// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/renderer/src/features/marketplace/installed-rows.tsx
import { type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import type { AgentId } from '@shared/thread'
import { AgentMark } from '@renderer/components/agents/agent-mark'
import { useHostScope } from '@renderer/stores/host-scope'
import { useAgentName, useChoosableAgents } from './hooks'
import { MarketStatus } from './market-ui'
import { glideMarketRows, opens } from './market-rows'

/** Keeps a press on a row's own controls from opening the row. */
const still = {
  onClick: (event: { stopPropagation: () => void }) => event.stopPropagation(),
  onKeyDown: (event: { stopPropagation: () => void }) => event.stopPropagation(),
}

/** A list of rows in one frame, with the hover fill gliding between them. */
export function RowList({ children }: { children: ReactNode }) {
  return (
    <div ref={glideMarketRows} className="mkt-have">
      {children}
    </div>
  )
}

export function InstalledRow({
  name,
  tile,
  maker,
  description,
  open,
  middle,
  off,
  warn,
  status,
  tone,
  action,
  end,
}: {
  name: string
  tile: ReactNode
  maker: string
  description?: string | null
  open: () => void
  middle?: ReactNode
  off?: boolean
  warn?: string | null
  status?: string | null
  tone?: 'ok' | 'off' | 'new'
  action?: ReactNode
  end?: ReactNode
}) {
  const { t } = useTranslation('marketplace')
  const text = off ? t('market.is.off') : warn || status || t('market.is.on')
  return (
    <div className="mkt-row" data-off={off ? '' : undefined} {...opens(open)} aria-label={name}>
      {tile}
      <div title={description || name}>
        <b>{name}</b>
        <small title={maker}>{maker}</small>
      </div>
      {middle ?? <span className="mkt-who" />}
      <span className="mkt-row__state" title={text}>
        <MarketStatus tone={off ? 'off' : warn ? 'warn' : (tone ?? 'ok')}>{text}</MarketStatus>
      </span>
      <span className="mkt-row__a" {...still}>
        {action}
      </span>
      <span {...still}>{end}</span>
    </div>
  )
}
export function AgentsUse({
  agents,
  named = false,
}: {
  agents: 'all' | readonly AgentId[]
  /** Says which, even where they are all there is: the thing is kept by them, not given to them. */
  named?: boolean
}) {
  const { t, i18n } = useTranslation('marketplace')
  const { hostId } = useHostScope()
  const choosable = useChoosableAgents()
  const agentName = useAgentName()
  const everyone =
    agents === 'all' ||
    (!named && choosable.length > 0 && choosable.every((agent) => agents.includes(agent.id)))
  const ids = everyone ? choosable.map((agent) => agent.id) : [...agents]
  const names = new Intl.ListFormat(i18n.language).format(ids.map((id) => agentName(id)))
  return (
    <span className="mkt-who" title={names || undefined}>
      {ids.slice(0, 3).map((id) => (
        <AgentMark key={id} agent={id} size={14} hostId={hostId} dot={null} />
      ))}
      <span>
        {everyone
          ? t('market.item.allAgents')
          : ids.length === 0
            ? t('redesign.installed.noAgents')
            : ids.length <= 2
              ? names
              : t('kettu.agents', { count: ids.length })}
      </span>
    </span>
  )
}
