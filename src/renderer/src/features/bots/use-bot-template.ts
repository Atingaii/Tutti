import { useEffect, useEffectEvent, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { RoleDraft } from '@shared/agent-host'
import { BOT_ROLE_CHARS, type BotExampleId, type BotExampleSpec } from '@shared/bots'
import { errorMessage, hostAt } from '@renderer/lib/host'
import type { BotRoleTemplate } from '@renderer/stores/view'

export type TemplateChoice =
  | { kind: 'blank' }
  | { kind: 'example'; spec: BotExampleSpec; title: string; description: string; body: string }
  | { kind: 'saved'; source: RoleDraft }

/** Read only the chosen revision. A Bot gets a copy of the instructions, never the template's tools. */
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
  const [error, setError] = useState('')
  const [copied, setCopied] = useState('')

  function choose(choice: TemplateChoice) {
    setError('')
    if (choice.kind === 'saved') {
      onTemplate(choice.source)
      setCopied(choice.source.title)
    } else {
      onExample(choice.kind === 'example' ? choice.spec.id : null)
      setCopied(choice.kind === 'example' ? choice.title : '')
    }
  }

  // The direct "Create Bot" shortcut in Settings opens the editor without the gallery.
  const apply = useEffectEvent((source: RoleDraft, requested: BotRoleTemplate) => {
    if (source.version !== requested.version) setError(t('create.templateChanged'))
    else if (source.body.length > BOT_ROLE_CHARS)
      setError(t('create.templateTooLong', { max: BOT_ROLE_CHARS }))
    else choose({ kind: 'saved', source })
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

  return {
    loading: Boolean(reading),
    error,
    copied,
    hasDraft,
    choose,
    reset() {
      setError('')
      setCopied('')
    },
  }
}
