import { lazy, Suspense, useState } from 'react'
import { ArrowDown01Icon, ArrowRight01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { BotView } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Glyph } from '@renderer/features/shell/glyph'
import { botHost } from '@renderer/lib/host'
import { useBotsStore } from '@renderer/stores/bots'
import { usePersonalBotChat } from './bot-page-model'

const BotItems = lazy(() => import('./bot-items'))

export function BotItemDisclosure({
  bot,
  offline,
  itemId,
}: {
  bot: BotView
  offline?: boolean
  itemId?: string
}) {
  const { t } = useTranslation('bots')
  const [open, setOpen] = useState(false)
  const home = useBotsStore((s) => s.homes[bot.id] ?? null) ?? botHost(bot.id)
  const personal = usePersonalBotChat(bot.id)
  if (!personal) return null
  return (
    <section data-bot-items="" className="mb-3 min-w-0">
      <Button size="sm" variant="ghost" aria-expanded={open} onClick={() => setOpen(!open)}>
        <Glyph icon={open ? ArrowDown01Icon : ArrowRight01Icon} size={14} />
        {itemId ? t('items.linked') : t('items.title')}
      </Button>
      {open &&
        (offline ? (
          <p className="text-small text-secondary">{t('items.offline')}</p>
        ) : (
          <Suspense fallback={<Skeleton className="h-16" />}>
            <BotItems
              key={JSON.stringify([
                home,
                bot.id,
                itemId,
                bot.coordination?.enabled,
                bot.grants,
                bot.chats?.map((chat) => chat.sessionId),
              ])}
              bot={bot}
              home={home}
              initialId={itemId}
            />
          </Suspense>
        ))}
    </section>
  )
}
