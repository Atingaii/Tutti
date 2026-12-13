import { useTranslation } from 'react-i18next'
import type { ProviderModel } from '@shared/providers'
import { SetButton } from '../controls'

export function ModelSelection({
  models,
  visible = models,
  busy,
  onChange,
}: {
  models: readonly ProviderModel[]
  visible?: readonly ProviderModel[]
  busy: boolean
  onChange: (next: ProviderModel[]) => void
}) {
  const { t } = useTranslation('settings')
  if (!visible.length) return null
  const enabled = visible.filter((model) => model.enabled).length
  const apply = (value: boolean | null) => {
    const ids = new Set(visible.map((model) => model.id))
    onChange(
      models.map((model) => {
        if (!ids.has(model.id) || model.enabled === value) return model
        return { ...model, enabled: value ?? !model.enabled, userModified: true }
      }),
    )
  }
  return (
    <div className="flex flex-wrap items-center gap-1">
      <span className="k-fact k-num">
        {t('providers.selectedCount', { count: enabled, total: visible.length })}
      </span>
      <SetButton
        size="sm"
        variant="ghost"
        disabled={busy || enabled === visible.length}
        onClick={() => apply(true)}
      >
        {t('providers.selectAll')}
      </SetButton>
      <SetButton
        size="sm"
        variant="ghost"
        disabled={busy || enabled === 0}
        onClick={() => apply(false)}
      >
        {t('providers.selectNone')}
      </SetButton>
      <SetButton size="sm" variant="ghost" disabled={busy} onClick={() => apply(null)}>
        {t('providers.invert')}
      </SetButton>
    </div>
  )
}
