import { GridViewIcon } from '@hugeicons/core-free-icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTrigger,
} from '@renderer/components/ui/dialog'
import { hostScope, LOCAL_SCOPE } from '@renderer/stores/host-scope'
import type { useBotTemplate } from './use-bot-template'
import TemplateGallery, { type TemplatePickerProps } from './template-gallery'

/** New Bots, room invitations, the Bot editor and Settings use the same catalog on this computer. */
export function TemplatePicker({
  scope,
  mode,
  current,
  hasDraft,
  disabled,
  onPick,
}: TemplatePickerProps) {
  const { t } = useTranslation(['bots', 'settings'])
  const [open, setOpen] = useState(false)
  const library = mode === 'library'
  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (next) {
          const store = scope.useMarketplaceStore.getState()
          if (!store.commandsAndRolesLoading) void store.loadCommandsAndRoles()
        }
        setOpen(next)
      }}
    >
      <DialogTrigger
        disabled={disabled}
        type="button"
        render={<Button variant={library ? 'outline' : 'quiet'} size="sm" />}
      >
        <Icon icon={GridViewIcon} size={14} />
        {library ? t('settings:roles.actions.new') : t('create.fromExample')}
      </DialogTrigger>
      <DialogContent
        forceOverlay
        className="flex h-[calc(100dvh-2rem)] w-[calc(100%-2rem)] min-h-0 flex-col gap-0 overflow-hidden p-0 sm:max-w-4xl md:max-h-160 phone:overflow-hidden"
      >
        <DialogDescription className="sr-only">{t('gallery.help')}</DialogDescription>
        <TemplateGallery
          scope={scope}
          mode={mode}
          current={current}
          hasDraft={hasDraft}
          disabled={disabled}
          onPick={(choice) => {
            if (disabled) return
            setOpen(false)
            onPick(choice)
          }}
        />
      </DialogContent>
    </Dialog>
  )
}

export function BotTemplatePicker({
  home,
  disabled,
  picker,
  existing = false,
  current,
}: {
  current: TemplatePickerProps['current']
  home: string | null
  disabled?: boolean
  picker: ReturnType<typeof useBotTemplate>
  existing?: boolean
}) {
  return (
    <TemplatePicker
      key={home}
      scope={home === null ? LOCAL_SCOPE : hostScope(home)}
      mode={existing ? 'edit' : 'new'}
      current={current}
      hasDraft={picker.hasDraft}
      onPick={picker.choose}
      disabled={disabled || picker.loading}
    />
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
