import type { SessionSummary } from '@shared/agent-host'
import { exportWith } from '@renderer/features/artifacts/menu-entries'
import { fullTime } from '@renderer/lib/format'
import { hostAt } from '@renderer/lib/host'
import { i18n } from '@renderer/lib/i18n'
import { agentName } from '@renderer/stores/agents'
import { hostOfSession, sessionTitle } from '@renderer/stores/sessions'
import { sideMarkdown, wholeSideHistory } from './side-history'

export function exportSideChat(summary: SessionSummary, chatId?: string): void {
  const sessionId = summary.id
  const hostId = hostOfSession(summary)
  const t = i18n.t
  const title = t('session:sideChat.exportTitle', { title: sessionTitle(summary) })
  exportWith(
    title,
    async () => {
      const { session } = await hostAt(hostId, 'sessions.snapshot', { sessionId })
      const side = session.sideChat
      const changed = t('session:sideChat.changed')
      if (!side || side.chat?.id !== chatId || !side.entries.length) throw new Error(changed)
      const entries = await wholeSideHistory(
        side,
        (id, before) => hostAt(hostId, 'sessions.sidePage', { sessionId, chatId: id, before }),
        changed,
      )
      const facts = [
        t('sidebar:export.started', { date: fullTime(entries[0]!.askedAt) }),
        t('sidebar:export.exportedAt', { date: fullTime(Date.now()) }),
      ]
      const markdown = sideMarkdown(title, facts, entries, {
        you: t('sidebar:export.you'),
        attachments: t('sidebar:export.attachments'),
        image: (number) => t('sidebar:export.image', { number }),
        agent: (id) => agentName(id, hostId),
        step: ({ kind, title }) => t(`session:sideChat.step.${kind}`, { title }),
        status: (status) => {
          switch (status) {
            case 'failed':
              return t('session:status.failed')
            case 'answering':
              return t('session:sideChat.answering')
            case 'stopped':
              return t('session:sideChat.stopped')
            case 'answered':
              return ''
          }
        },
      })
      return window.tutti.dialogs.exportConversation(title, markdown)
    },
    {
      exporting: t('sidebar:export.exporting', { title }),
      exported: t('sidebar:export.exported', { title }),
      failed: (error) => t('sidebar:export.failed', { title, error }),
    },
  )
}
