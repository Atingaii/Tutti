import { ArrowDown01Icon, MagicWand01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { BOT_EXAMPLES } from '@shared/bots'
import { Icon } from '@renderer/components/affect/app-shell'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { hostScope, LOCAL_SCOPE } from '@renderer/stores/host-scope'
import { Button } from '@renderer/components/affect/button'
import type { useBotTemplate } from './use-bot-template'

/** Bot creation, Room invitations and editing share this picker. Fetch only the selected host's list. */
export function BotTemplateMenu({
  home,
  disabled,
  picker,
  existing = false,
}: {
  home: string | null
  disabled?: boolean
  picker: ReturnType<typeof useBotTemplate>
  existing?: boolean
}) {
  const { t } = useTranslation('bots')
  const { useMarketplaceStore } = home === null ? LOCAL_SCOPE : hostScope(home)
  const data = useMarketplaceStore((s) => s.commandsAndRoles)
  const error = useMarketplaceStore((s) => s.commandsAndRolesError)
  const loading = useMarketplaceStore((s) => s.commandsAndRolesLoading)
  const templates = data?.roleEditing ? data.roles : []
  const refresh = () => {
    const state = useMarketplaceStore.getState()
    if (!state.commandsAndRolesLoading) void state.loadCommandsAndRoles()
  }
  return (
    <DropdownMenu
      onOpenChange={(open) => {
        if (open) refresh()
      }}
    >
      <DropdownMenuTrigger
        type="button"
        className="kbn-quiet"
        disabled={disabled || picker.loading}
      >
        <Icon icon={MagicWand01Icon} size={14} />
        {t('create.fromExample')}
        <Icon icon={ArrowDown01Icon} size={12} />
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-72 max-w-(--available-width)">
        <DropdownMenuGroup>
          <DropdownMenuLabel>{t('create.examples')}</DropdownMenuLabel>
          {BOT_EXAMPLES.map((spec) => (
            <DropdownMenuItem key={spec.id} onClick={() => picker.choose({ example: spec.id })}>
              <span className="min-w-0">
                <span className="block">{t(`examples.${spec.id}.name`)}</span>
                <span className="block text-small text-secondary">
                  {t(`examples.${spec.id}.description`)}
                </span>
              </span>
            </DropdownMenuItem>
          ))}
        </DropdownMenuGroup>
        {(loading || error || templates.length > 0) && (
          <DropdownMenuGroup>
            <DropdownMenuSeparator />
            <DropdownMenuLabel>{t('create.roleTemplates')}</DropdownMenuLabel>
            {loading && <DropdownMenuItem disabled>{t('create.readingTemplate')}</DropdownMenuItem>}
            {error && (
              <DropdownMenuItem onClick={refresh}>{t('create.retryTemplates')}</DropdownMenuItem>
            )}
            {templates.map(({ name, version, title, description, pluginId, origin }) => (
              <DropdownMenuItem
                key={name}
                disabled={origin === 'user' && !version}
                onClick={() => picker.choose({ template: { name, version } })}
              >
                <span className="min-w-0">
                  <span className="block truncate">{title}</span>
                  <span className="block truncate text-small text-secondary">
                    {[pluginId, description || name].filter(Boolean).join(' · ')}
                  </span>
                </span>
              </DropdownMenuItem>
            ))}
          </DropdownMenuGroup>
        )}
        <DropdownMenuSeparator />
        {!existing && (
          <DropdownMenuItem onClick={() => picker.choose({ example: null })}>
            {t('create.blank')}
          </DropdownMenuItem>
        )}
        <p className="kbn-menu-note">
          {t(existing ? 'manage.templateNote' : 'create.exampleNote')}
        </p>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

export function BotTemplateNotice({
  picker,
  existing = false,
}: {
  picker: ReturnType<typeof useBotTemplate>
  existing?: boolean
}) {
  const { t } = useTranslation('bots')
  if (picker.replace)
    return (
      <div role="alert" className="mb-2 flex flex-wrap items-center gap-2 text-small">
        <span className="flex-1">{t('create.replacePrompt')}</span>
        <Button type="button" size="sm" variant="secondary" onClick={picker.cancel}>
          {t('create.cancel')}
        </Button>
        <Button type="button" size="sm" onClick={picker.replace}>
          {t('create.replace')}
        </Button>
      </div>
    )
  if (picker.error)
    return (
      <p role="alert" className="mb-2 text-small text-danger wrap-anywhere">
        {picker.error}
      </p>
    )
  if (!picker.loading && !picker.copied) return null
  return (
    <p role="status" className="mb-2 text-small text-secondary wrap-anywhere">
      {picker.loading
        ? t('create.readingTemplate')
        : t(existing ? 'manage.templatePreview' : 'create.copiedTemplate', { name: picker.copied })}
    </p>
  )
}
