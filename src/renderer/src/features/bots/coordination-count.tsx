import { useRef, useState } from 'react'
import { NumberField } from '@base-ui/react/number-field'
import { Add01Icon, MinusSignIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { BOT_REVIEW_LIMIT } from '@shared/bot-review'
import { Icon } from '@renderer/components/affect/app-shell'

const step =
  'focus-ring grid size-8 shrink-0 place-items-center rounded-md text-secondary enabled:hover:bg-hover enabled:active:bg-accent disabled:opacity-40 pointer-coarse:size-9'

/** Save once per completed adjustment. A number being typed can still be cancelled. */
export function CoordinationCount({
  label,
  value,
  disabled,
  busy,
  save,
}: {
  label: string
  value: number
  disabled: boolean
  busy: boolean
  save: (next: number) => Promise<void>
}) {
  const { t } = useTranslation('bots')
  const [draft, setDraft] = useState<number | null>()
  const cancelled = useRef(false)
  const committing = useRef(false)
  async function commit(next: number | null) {
    if (committing.current) return
    if (cancelled.current || disabled || busy || next === null || next === value) {
      setDraft(undefined)
      return
    }
    committing.current = true
    try {
      await save(next)
    } finally {
      committing.current = false
      setDraft(undefined)
    }
  }

  return (
    <NumberField.Root
      render={<span />}
      min={0}
      max={BOT_REVIEW_LIMIT}
      smallStep={1}
      snapOnStep
      disabled={disabled}
      readOnly={busy}
      value={draft === undefined ? value : draft}
      onValueChange={setDraft}
      onValueCommitted={(next) => void commit(next)}
    >
      <NumberField.Group
        render={<span />}
        className="inline-flex items-center rounded-lg border border-border bg-subtle text-control"
      >
        <NumberField.Decrement className={step} aria-label={t('coordination.decrease', { label })}>
          <Icon icon={MinusSignIcon} size={14} />
        </NumberField.Decrement>
        <NumberField.Input
          aria-label={label}
          inputMode="numeric"
          className="focus-ring h-8 w-8 rounded-md bg-transparent text-center font-medium tabular-nums"
          onFocus={(event) => event.currentTarget.select()}
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing || event.keyCode === 229) return
            if (event.key !== 'Escape' && event.key !== 'Enter') return
            event.preventDefault()
            event.stopPropagation()
            cancelled.current = event.key === 'Escape'
            event.currentTarget.blur()
            if (cancelled.current) setDraft(undefined)
            cancelled.current = false
          }}
        />
        <NumberField.Increment className={step} aria-label={t('coordination.increase', { label })}>
          <Icon icon={Add01Icon} size={14} />
        </NumberField.Increment>
      </NumberField.Group>
    </NumberField.Root>
  )
}
