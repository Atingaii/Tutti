import { Add01Icon, Cancel01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { PROVIDER_PROTOCOLS } from '@shared/providers'
import { Icon } from '@renderer/components/affect/app-shell'
import { DIALOG_MONO_FIELD, SettingsField } from '../settings-dialog'

export function EndpointFields({
  urls,
  onChange,
  invalid,
  local,
}: {
  urls: string[]
  onChange: (urls: string[]) => void
  invalid: boolean
  local?: boolean
}) {
  const { t } = useTranslation('settings')
  return (
    <SettingsField
      label={t('providers.add.endpointsLabel')}
      hint={t(local ? 'providers.add.endpointsLocalHint' : 'providers.add.endpointsHint')}
    >
      <div className="kmp-protos">
        {urls.map((url, index) => (
          <div className="kmp-proto" key={index}>
            <input
              className={DIALOG_MONO_FIELD}
              value={url}
              aria-label={t('providers.add.endpointsLabel') + ' ' + (index + 1)}
              aria-invalid={invalid}
              placeholder={t('providers.add.endpointPlaceholder')}
              spellCheck={false}
              onChange={(e) =>
                onChange(urls.map((value, i) => (i === index ? e.target.value : value)))
              }
            />
            {urls.length > 1 && (
              <button
                type="button"
                className="ui-as-icon-btn"
                aria-label={t('providers.add.removeEndpoint')}
                onClick={() => onChange(urls.filter((_, i) => i !== index))}
              >
                <Icon icon={Cancel01Icon} size={14} />
              </button>
            )}
          </div>
        ))}
        {invalid && (
          <p role="alert" className="ui-sg-hint k-error">
            {t('providers.add.invalidUrl')}
          </p>
        )}
        {urls.length < PROVIDER_PROTOCOLS.length && (
          <button type="button" className="kmp-add" onClick={() => onChange([...urls, ''])}>
            <Icon icon={Add01Icon} size={14} />
            {t('providers.add.addEndpoint')}
          </button>
        )}
      </div>
    </SettingsField>
  )
}
