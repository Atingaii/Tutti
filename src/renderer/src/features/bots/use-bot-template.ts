import { useEffect, useEffectEvent, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { RoleDraft } from '@shared/agent-host'
import { BOT_ROLE_CHARS, type BotExampleId } from '@shared/bots'
import { errorMessage, hostAt } from '@renderer/lib/host'
import type { BotRoleTemplate } from '@renderer/stores/view'

export type BotTemplateChoice = { example: BotExampleId | null } | { template: BotRoleTemplate }

/** Read from the Bot's home. A draft gets a copy of the instructions, never the template's tools. */
export function useBotTemplate({
  home,
  initial,
  hasDraft,
  onTemplate,
  onExample,
}: {
  home: string | null
  initial?: BotRoleTemplate
  hasDraft: boolean
  onTemplate: (source: RoleDraft) => void
  onExample: (id: BotExampleId | null) => void
}) {
  const { t } = useTranslation('bots')
  const [reading, read] = useState<BotRoleTemplate | null>(initial ?? null)
  const [replacement, confirm] = useState<BotTemplateChoice | null>(null)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState('')
  const apply = useEffectEvent((source: RoleDraft, requested: BotRoleTemplate) => {
    if (source.version !== requested.version) setError(t('create.templateChanged'))
    else if (source.body.length > BOT_ROLE_CHARS)
      setError(t('create.templateTooLong', { max: BOT_ROLE_CHARS }))
    else {
      onTemplate(source)
      setCopied(source.title)
    }
  })
  useEffect(() => {
    if (!reading) return
    let current = true
    void hostAt(home, 'roles.read', { name: reading.name })
      .then(
        (source) => {
          if (current) apply(source, reading)
        },
        (reason: unknown) => {
          if (current) setError(errorMessage(reason))
        },
      )
      .finally(() => {
        if (current) read(null)
      })
    return () => {
      current = false
    }
  }, [home, reading])
  function reset() {
    confirm(null)
    setError('')
    setCopied('')
  }
  function select(next: BotTemplateChoice) {
    reset()
    if ('template' in next) read(next.template)
    else {
      onExample(next.example)
      if (next.example) setCopied(t(`examples.${next.example}.name`))
    }
  }
  return {
    loading: Boolean(reading),
    error,
    copied,
    choose(next: BotTemplateChoice) {
      if (hasDraft) {
        setError('')
        confirm(next)
      } else select(next)
    },
    replace: replacement ? () => select(replacement) : null,
    cancel: () => confirm(null),
    reset,
  }
}
