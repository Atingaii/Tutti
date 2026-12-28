import { type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { RoleDraft } from '@shared/agent-host'
import type { CommandsAndRolesResult, MarketRoleItem } from '@shared/marketplace'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { Input } from '@renderer/components/ui/input'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage } from '@renderer/lib/host'
import { isWeb } from '@renderer/lib/platform'
import { useHostScope } from '@renderer/stores/host-scope'
import type { RoleTemplateDraft } from '@renderer/stores/marketplace'
import { openBotEditor } from '@renderer/stores/view'
import { MoreHorizontalIcon } from '@hugeicons/core-free-icons'
import { Icon } from '@renderer/components/affect/app-shell'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { TemplatePicker } from '../bots/bot-template-picker'
import type { TemplateChoice } from '../bots/use-bot-template'
import { BlockLine } from './rows'
import { SetButton } from './controls'

import { type Editor, forgetDraft, newTemplate, refreshRoles } from './role-drafts'
import { RoleEditor } from './role-editor'

type Selection = Editor | { kind: 'delete'; role: MarketRoleItem }

export default function RoleLibrary({
  data,
  text,
  primary,
}: {
  data: CommandsAndRolesResult
  text: ReactNode
  primary: string | null
}) {
  const { t } = useTranslation(['settings', 'common'])
  const scope = useHostScope()
  const [selection, select] = useState<Selection | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [expanded, setExpanded] = useState(false)
  const [filter, setFilter] = useState('')
  const drafts = scope.useMarketplaceStore((s) => s.roleDrafts).filter((d) => d.primary === primary)
  const resume = (kept: RoleTemplateDraft) => {
    setError('')
    select({ kind: kept.kind, initial: kept.initial, kept })
  }
  function start(choice: TemplateChoice) {
    setError('')
    select(newTemplate(scope, data.roles, choice))
  }
  async function open(role: MarketRoleItem, copy: boolean) {
    if (busy) return
    const kept =
      !copy &&
      drafts.find((d) => d.kind === 'edit' && d.initial.slug === role.name.split(':').pop())
    if (kept) return resume(kept)
    setError('')
    setBusy(true)
    try {
      const source = await scope.request('roles.read', { name: role.name })
      if (source.version !== role.version || (!copy && !source.version))
        throw new Error(t('roles.library.changed'))
      if (copy) start({ kind: 'saved', source })
      else select({ kind: 'edit', initial: source })
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  async function change(item: Selection, draft?: RoleDraft) {
    if (busy) return
    setError('')
    setBusy(true)
    try {
      if (item.kind === 'delete' && item.role.version) {
        await scope.request('roles.delete', {
          slug: item.role.name.split(':').pop()!,
          version: item.role.version,
        })
      } else if (draft) {
        await scope.request('roles.save', draft)
        if (item.kind !== 'delete') forgetDraft(scope, item.kept)
      } else return
      await refreshRoles(scope)
      toast(
        t(
          item.kind === 'delete'
            ? 'roles.toast.deleted'
            : item.kind === 'edit' && draft?.version
              ? 'roles.toast.updated'
              : 'roles.toast.created',
        ),
      )
      select(null)
      setFilter('')
      setExpanded(true)
    } catch (e) {
      setError(errorMessage(e))
      if (item.kind === 'edit') void scope.useMarketplaceStore.getState().loadCommandsAndRoles()
    } finally {
      setBusy(false)
    }
  }
  const close = () => {
    if (!busy) {
      select(null)
      setError('')
    }
  }
  const needle = filter.trim().toLowerCase()
  const matches = data.roles.filter((r) =>
    [r.title, r.name, r.description, r.pluginId].join(' ').toLowerCase().includes(needle),
  )

  const visible = needle || expanded ? matches : matches.slice(0, 3)
  return (
    <div className="k-bots-manage">
      <BlockLine text={text}>
        {!isWeb && (
          <SetButton variant="ghost" onClick={() => void scope.api.showItem(data.rolesDir)}>
            {t('roles.actions.openFolder')}
          </SetButton>
        )}
        <TemplatePicker scope={scope} mode="library" disabled={busy} onPick={start} />
      </BlockLine>
      {drafts.length > 0 && (
        <div className="grid min-w-0 gap-1 border-t border-border pt-2">
          <p className="text-hint text-secondary">{t('roles.library.draftNote')}</p>
          {drafts.map((d) => {
            const title = d.value.title.trim() || d.value.slug || t('roles.editor.newTitle')
            return (
              <div key={d.id} className="flex min-w-0 items-center gap-2">
                <span className="min-w-0 flex-1 truncate text-small" title={title}>
                  {title}
                </span>
                <SetButton
                  disabled={busy}
                  aria-label={t('roles.library.resume', { title })}
                  onClick={() => resume(d)}
                >
                  {t('roles.library.continue')}
                </SetButton>
              </div>
            )
          })}
        </div>
      )}
      {(data.roles.length > 5 || filter) && (
        <Input
          type="search"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
          placeholder={t('roles.library.search')}
          aria-label={t('roles.library.search')}
        />
      )}
      {busy && !selection && (
        <p role="status" className="text-small text-secondary">
          {t('roles.library.loading')}
        </p>
      )}
      {error && !selection && (
        <p role="alert" className="text-small text-danger wrap-anywhere">
          {error}
        </p>
      )}

      {needle && !matches.length && (
        <p className="text-small text-secondary">{t('roles.library.noResult')}</p>
      )}
      {visible.length > 0 && (
        <div className="divide-y divide-border border-t border-border">
          {visible.map((role) => {
            const own = role.origin === 'user'
            const detail = [role.pluginId, role.description || role.name]
              .filter(Boolean)
              .join(' · ')
            const info = [
              role.name,
              role.suggests,
              role.needs?.skills.length
                ? t('roles.needsSkills', { items: role.needs.skills.join(', ') })
                : null,
              role.needs?.mcp.length
                ? t('roles.needsMcp', { items: role.needs.mcp.join(', ') })
                : null,
            ]
              .filter(Boolean)
              .join('\n')
            return (
              <div key={role.name} className="flex flex-wrap items-center gap-2 pt-2 not-last:pb-2">
                <div className="min-w-0 basis-36 grow wrap-anywhere" title={info}>
                  <div className="text-ui font-medium">{role.title}</div>
                  <p className="line-clamp-2 text-small text-secondary">{detail}</p>
                </div>
                <div className="flex items-center gap-1">
                  <SetButton
                    size="sm"
                    disabled={busy || (own && !role.version)}
                    aria-label={t('roles.actions.createBotAria', { title: role.title })}
                    onClick={() =>
                      openBotEditor(null, {
                        hostId: scope.hostId,
                        template: { name: role.name, version: role.version },
                      })
                    }
                  >
                    {t('roles.actions.createBot')}
                  </SetButton>
                  <DropdownMenu>
                    <DropdownMenuTrigger
                      disabled={busy}
                      aria-label={t('roles.actions.more', { title: role.title })}
                      render={<Button variant="ghost" size="icon-sm" />}
                    >
                      <Icon icon={MoreHorizontalIcon} size={16} />
                    </DropdownMenuTrigger>
                    <DropdownMenuContent align="end">
                      {own && (
                        <DropdownMenuItem
                          disabled={!role.version}
                          onClick={() => void open(role, false)}
                        >
                          {t('roles.actions.edit')}
                        </DropdownMenuItem>
                      )}
                      <DropdownMenuItem onClick={() => void open(role, true)}>
                        {t(own ? 'roles.library.copy' : 'roles.actions.copyAsCustom')}
                      </DropdownMenuItem>
                      {own && (
                        <>
                          <DropdownMenuSeparator />
                          <DropdownMenuItem
                            variant="destructive"
                            disabled={!role.version}
                            aria-label={t('roles.actions.deleteAria', { title: role.title })}
                            onClick={() => {
                              setError('')
                              select({ kind: 'delete', role })
                            }}
                          >
                            {t('roles.deleteConfirm.confirm')}
                          </DropdownMenuItem>
                        </>
                      )}
                    </DropdownMenuContent>
                  </DropdownMenu>
                </div>
              </div>
            )
          })}
        </div>
      )}
      {!needle && matches.length > 3 && (
        <div>
          <SetButton
            size="sm"
            variant="ghost"
            aria-expanded={expanded}
            onClick={() => setExpanded(!expanded)}
          >
            {expanded
              ? t('agents.commandsAndRoles.hide')
              : t('roles.actions.showAll', { count: matches.length })}
          </SetButton>
        </div>
      )}
      {selection?.kind === 'delete' ? (
        <Dialog
          open
          onOpenChange={(next) => {
            if (!next) close()
          }}
        >
          <DialogContent forceOverlay showCloseButton={!busy}>
            <DialogTitle className="pr-6 wrap-anywhere">
              {t('roles.deleteConfirm.title', { title: selection.role.title })}
            </DialogTitle>
            <DialogDescription>{t('roles.deleteConfirm.description')}</DialogDescription>
            {error && (
              <p role="alert" className="text-small text-danger wrap-anywhere">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              <Button disabled={busy} variant="outline" onClick={close}>
                {t('common:actions.cancel')}
              </Button>
              <Button disabled={busy} variant="destructive" onClick={() => void change(selection)}>
                {t('roles.deleteConfirm.confirm')}
              </Button>
            </div>
          </DialogContent>
        </Dialog>
      ) : (
        selection && (
          <RoleEditor
            editor={selection}
            fromSettings
            roles={data.roles}
            busy={busy}
            close={close}
            error={error}
            save={(draft) => void change(selection, draft)}
          />
        )
      )}
    </div>
  )
}
