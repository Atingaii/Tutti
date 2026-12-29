import { useTranslation } from 'react-i18next'
import { ArrowDown01Icon, Cancel01Icon } from '@hugeicons/core-free-icons'
import { useShallow } from 'zustand/react/shallow'
import { memberKey, type BotRecipient } from '@shared/bot-rooms'
import { botChats } from '@shared/bots'
import { Button } from '@renderer/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { BotAvatar } from '@renderer/features/bots/bot-avatar'
import {
  canLinkWork,
  canResumeWork,
  clientHost,
  worksFor,
  roomAssistant,
} from '@renderer/features/bots/room-model'
import { Glyph } from '@renderer/features/shell/glyph'
import { botHost } from '@renderer/lib/host'
import { useBotsStore } from '@renderer/stores/bots'
import { useResolvedHostLabel } from '@renderer/stores/hosts'
import { setDraftAddress, useDraftAddress, type DraftAddress } from './drafts'

function Recipient({
  draft,
  address,
  recipient,
}: {
  draft: string
  address: DraftAddress
  recipient: BotRecipient
}) {
  const { t } = useTranslation('bots')
  const key = memberKey(recipient)
  const host = clientHost(recipient.hostId, botHost(address.botId))
  const hostName = useResolvedHostLabel(host)
  const chair = useBotsStore((s) => s.byId[address.botId])
  const target = useBotsStore((s) =>
    s.homes[recipient.botId] === host ? s.byId[recipient.botId] : undefined,
  )
  const assistant = roomAssistant(chair, address.chatId, recipient)
  const profile = assistant ?? target
  const name = profile?.name ?? recipient.botId
  const chat = chair ? botChats(chair).find((c) => c.id === address.chatId) : undefined
  const works = useBotsStore(
    useShallow((s) => (chair && chat ? worksFor(chair, chat, recipient, s.requestsById) : [])),
  )
  const selected = works.find((w) => w.id === (recipient.requestId ?? recipient.previousRequestId))
  const others = address.recipients.filter((r) => memberKey(r) !== key)
  const choose = address.choose?.filter((k) => k !== key)
  const needsChoice = address.choose?.includes(key)
  const pick = (id?: string, nextSession = false) => {
    const next = {
      botId: recipient.botId,
      hostId: recipient.hostId,
      ...(id ? (nextSession ? { previousRequestId: id } : { requestId: id }) : {}),
    }
    setDraftAddress(draft, {
      ...address,
      recipients: address.recipients.map((r) => (memberKey(r) === key ? next : r)),
      choose,
    })
  }
  const hint = needsChoice
    ? t('rooms.choose')
    : recipient.previousRequestId
      ? selected && canLinkWork(selected, host)
        ? t('rooms.linkedSession') + ' · ' + selected.title
        : t('rooms.missingWork')
      : recipient.requestId
        ? selected && canResumeWork(selected, host)
          ? t('rooms.resume') + ' · ' + selected.title
          : t('rooms.missingWork')
        : t('rooms.newWork')
  return (
    <span className="flex min-w-0 max-w-full items-center gap-1 rounded-lg bg-subtle ps-2 text-small">
      {profile && (
        <BotAvatar name={profile.name} avatar={profile.avatar} botId={profile.id} size={16} />
      )}
      <DropdownMenu>
        <DropdownMenuTrigger
          render={
            <button
              type="button"
              className="focus-ring flex min-w-0 items-center gap-1 rounded-lg py-1 text-start"
              title={name + ' · ' + hostName + ' · ' + hint}
            />
          }
        >
          <span className="truncate">
            @{name} · {hostName} · {hint}
          </span>
          <Glyph icon={ArrowDown01Icon} size={12} />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="start" className="max-w-xs">
          {!target?.specialistOf && (
            <DropdownMenuItem onClick={() => pick()}>
              {t('rooms.newWork')} · {t(assistant ? 'rooms.roomOnly' : 'rooms.readOnly')}
            </DropdownMenuItem>
          )}
          {works.map((w) => {
            const resume = canResumeWork(w, host)
            const link = !target?.specialistOf && canLinkWork(w, host)
            return (
              <DropdownMenuItem
                key={w.id}
                disabled={!resume && !link}
                onClick={() => pick(w.id, link)}
              >
                <span className="flex min-w-0 flex-col">
                  <span className="truncate">
                    {w.title} · {w.id.slice(-6)}
                  </span>
                  <span className="truncate text-caption text-secondary">
                    {w.archivedAt !== null ? t('rooms.archived') : t(`requestStatus.${w.status}`)}
                    {resume
                      ? ' · ' + t('rooms.resume')
                      : link
                        ? ' · ' + t('rooms.linkedSession')
                        : ''}
                  </span>
                </span>
              </DropdownMenuItem>
            )
          })}
          {needsChoice && !works.some((w) => canResumeWork(w, host)) && (
            <DropdownMenuItem disabled>{t('rooms.unableToContinue')}</DropdownMenuItem>
          )}
        </DropdownMenuContent>
      </DropdownMenu>
      <Button
        variant="ghost"
        type="button"
        size="icon-compact"
        aria-label={t('rooms.reset', { name })}
        onClick={() =>
          setDraftAddress(
            draft,
            others.length ? { ...address, recipients: others, choose } : undefined,
          )
        }
      >
        <Glyph icon={Cancel01Icon} size={12} />
      </Button>
    </span>
  )
}

export function BotRecipients({ draft }: { draft: string }) {
  const address = useDraftAddress(draft)
  if (!address) return null
  return (
    <div className="flex min-w-0 flex-wrap items-center gap-1 px-2 pt-1">
      {address.recipients.map((r) => (
        <Recipient key={memberKey(r)} recipient={r} address={address} draft={draft} />
      ))}
    </div>
  )
}
