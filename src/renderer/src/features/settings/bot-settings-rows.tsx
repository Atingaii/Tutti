import {
  BOT_CONCURRENT_MAX,
  BOT_CONCURRENT_MIN,
  parseBotMaxConcurrent,
  resolveBotMaxConcurrentCommit,
} from '@shared/settings-draft-input'

import { type ReactNode, useState } from 'react'
import { Add01Icon, PlugSocketIcon, UserGroupIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import { marketplaceBrowsing } from '@renderer/lib/product'
import { Icon } from '@renderer/components/affect/app-shell'
import { BotAvatar } from '@renderer/features/bots/bot-avatar'
import { sortedBots, useBotsStore } from '@renderer/stores/bots'
import { useHostScope } from '@renderer/stores/host-scope'
import {
  openBotManage,
  openBotEditor,
  openMarketplace,
  openRoomsForHost,
} from '@renderer/stores/view'
import { ControlError, SetButton, SetInput, SettingSwitch } from './controls'
import { BlockLine } from './rows'
import { useApply } from './use-apply'
import { useBlurCommitDraft } from './use-blur-commit-draft'

export function BotManageRow({ text }: { text: ReactNode }) {
  const { t } = useTranslation('bots')
  const { hostId } = useHostScope()
  const [expanded, setExpanded] = useState(false)
  const bots = useBotsStore(
    useShallow((s) => sortedBots(s.byId).filter((bot) => (s.homes[bot.id] ?? null) === hostId)),
  )

  const quickBots = expanded ? bots : bots.slice(0, 3)
  const names = new Map<string, number>()
  for (const { name } of bots) names.set(name, (names.get(name) ?? 0) + 1)
  return (
    <div className="k-bots-manage">
      <BlockLine text={text}>
        <SetButton
          variant="primary"
          icon={<Icon icon={Add01Icon} size={14} />}
          onClick={() => openBotEditor(null, { hostId })}
        >
          {t('newBot')}
        </SetButton>
        <SetButton
          icon={<Icon icon={UserGroupIcon} size={14} />}
          onClick={() => openRoomsForHost(hostId)}
        >
          {t('rooms.title')}
        </SetButton>
        {marketplaceBrowsing && (
          <SetButton
            variant="secondary"
            icon={<Icon icon={PlugSocketIcon} size={14} />}
            onClick={() => openMarketplace({ tab: 'plugins', hostId })}
          >
            {t('channels.managePlugins')}
          </SetButton>
        )}
      </BlockLine>
      {quickBots.length > 0 && (
        <div className="k-bots-manage__list">
          {quickBots.map((bot) => (
            <SetButton
              key={bot.id}
              size="sm"
              variant="secondary"
              className="k-bots-manage__bot"
              title={bot.handle ? `${bot.name} @${bot.handle}` : bot.name}
              icon={<BotAvatar avatar={bot.avatar} name={bot.name} botId={bot.id} size={14} />}
              onClick={() => openBotManage(bot.id)}
            >
              {bot.name}
              {bot.handle && names.get(bot.name) !== 1 && (
                <span className="text-secondary"> @{bot.handle}</span>
              )}
            </SetButton>
          ))}
          {bots.length > 3 && (
            <SetButton
              variant="ghost"
              size="sm"
              aria-expanded={expanded}
              onClick={() => setExpanded(!expanded)}
            >
              {expanded ? t('create.showLess') : t('create.showAll', { count: bots.length })}
            </SetButton>
          )}
        </div>
      )}
    </div>
  )
}

/** Host-wide maximum concurrent Bot work sessions numeric input (empty = unlimited). */
export function BotMaxConcurrentField({ label }: { label: string }) {
  const { t } = useTranslation('settings')
  const { useSettingsStore } = useHostScope()
  const value = useSettingsStore((s) => s.settings.bots.maxConcurrent)
  const [apply, error] = useApply()
  const shown = value === null ? '' : String(value)
  const { draft, inputProps } = useBlurCommitDraft({
    value: shown,
    onCommit: (currentDraft) => {
      const resolved = resolveBotMaxConcurrentCommit(currentDraft, value)
      if (resolved.changed) apply({ bots: { maxConcurrent: resolved.value } })
      return resolved.outcome
    },
  })
  const invalid = draft !== null && draft.trim() !== '' && parseBotMaxConcurrent(draft) === null

  return (
    <>
      <ControlError
        error={
          invalid
            ? t('agents.bots.invalid', { min: BOT_CONCURRENT_MIN, max: BOT_CONCURRENT_MAX })
            : error
        }
      />
      <SetInput
        aria-label={label}
        aria-invalid={invalid || undefined}
        placeholder={t('agents.bots.unlimited')}
        inputMode="numeric"
        maxLength={2}
        spellCheck={false}
        autoComplete="off"
        className="k-input--short"
        {...inputProps}
      />
    </>
  )
}

/** Switch controlling whether regular session agents may invoke handoff_to_bot. */
export function BotAllowHandoffSwitch({ label }: { label: string }) {
  const { useSettingsStore } = useHostScope()
  const checked = useSettingsStore((s) => s.settings.bots.allowAgentHandoff)
  const [apply, error] = useApply()
  return (
    <>
      <ControlError error={error} />
      <SettingSwitch
        label={label}
        checked={checked}
        onChange={(next) => apply({ bots: { allowAgentHandoff: next } })}
      />
    </>
  )
}
