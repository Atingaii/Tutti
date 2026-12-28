import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { botChatOfSession, type BotRequest, type BotView } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import { LayerFeed, LayerName } from '@renderer/features/session/layer-feed'
import { useLayerExpiry, useLayerRead } from '@renderer/features/session/use-layer-read'
import { fullTime } from '@renderer/lib/format'
import { botHost, hostAt, sessionHost } from '@renderer/lib/host'
import { noProjectKey, useProjectsStore } from '@renderer/stores/projects'
import { usePersonalBotChat } from './bot-page-model'
import { isOwnerTask } from './bot-tasks'

export default function BotRelatedChanges({
  bot,
  request,
  followUp = false,
}: {
  bot: BotView
  request: BotRequest
  followUp?: boolean
}) {
  const personal = usePersonalBotChat(bot.id)
  const home = botHost(bot.id)
  const supported = useProjectsStore((s) => !!s.noProjects[noProjectKey(home)]?.layerfs)
  const sessionId = request.source.sessionId
  if (
    !supported ||
    !personal ||
    !bot.coordination?.enabled ||
    !isOwnerTask(bot, request) ||
    !sessionId ||
    sessionHost(sessionId) !== home ||
    request.targetHostId !== home ||
    request.workspace ||
    request.extraFolder ||
    request.archivedAt ||
    botChatOfSession(bot, sessionId)?.room
  )
    return null
  return <Related key={request.id} sessionId={sessionId} request={request} followUp={followUp} />
}

function Related({
  sessionId,
  request,
  followUp,
}: {
  sessionId: string
  request: BotRequest
  followUp: boolean
}) {
  const { t } = useTranslation('session')
  const [open, setOpen] = useState(false)
  const scope = JSON.stringify([request.id, request.itemId, request.updatedAt])
  const read = useLayerRead(sessionId, scope, () =>
    hostAt(sessionHost(sessionId), 'layerfs.access', { sessionId }),
  )
  const sources = read.data?.received.filter((g) => g.requestId === request.id)
  useLayerExpiry(read, sources ? Math.min(...sources.map((g) => g.expiresAt)) : undefined)
  if (read.error) return <p className="text-meta text-secondary">{t('layerfs.canContinue')}</p>
  if (!sources?.length) return null
  return (
    <div className="space-y-1 text-small" data-slot="layerfs-related">
      <div className="flex flex-wrap items-center gap-1">
        <Button
          type="button"
          size="xs"
          variant="link"
          aria-expanded={open}
          onClick={() => setOpen(!open)}
        >
          {t('layerfs.reviewFirst')}
        </Button>
        <span className="text-meta text-secondary">
          {fullTime(request.endedAt ?? request.updatedAt)}
        </span>
      </div>
      {open &&
        sources.map((g) => (
          <div key={g.id} className="space-y-1">
            <LayerName id={g.source} />
            <LayerFeed sessionId={sessionId} grants={[g]} grantId={g.id} />
          </div>
        ))}
      {followUp && <p className="text-meta text-secondary">{t('layerfs.keepAssigning')}</p>}
    </div>
  )
}
