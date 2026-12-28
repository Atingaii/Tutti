import { type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { RoleDraft } from '@shared/agent-host'
import type { CommandsAndRolesResult, MarketRoleItem } from '@shared/marketplace'
import { isRoleSlug } from '@shared/plugins'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { Input } from '@renderer/components/ui/input'
import { Textarea } from '@renderer/components/ui/textarea'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage } from '@renderer/lib/host'
import { isWeb } from '@renderer/lib/platform'
import { loadKettuRoles } from '@renderer/stores/tutti-roles'
import { useHostScope, type HostScope } from '@renderer/stores/host-scope'
import type { RoleTemplateDraft } from '@renderer/stores/marketplace'
import { useWebHostStore } from '@renderer/stores/web-host'
import { closeSettings, openBotEditor } from '@renderer/stores/view'
import { ArrowDown01Icon, MoreHorizontalIcon } from '@hugeicons/core-free-icons'
import { Icon } from '@renderer/components/affect/app-shell'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import { BlockLine } from './rows'
import { SetButton } from './controls'

const templates = ['reviewer', 'architect', 'translator'] as const
type Template = (typeof templates)[number]
const blank: RoleDraft = {
  slug: '',
  title: '',
  description: '',
  suggests: {},
  needs: { skills: [], mcp: [] },
  body: '',
}
type Editor = Pick<RoleTemplateDraft, 'kind' | 'initial'> & { kept?: RoleTemplateDraft }
type Selection = Editor | { kind: 'delete'; role: MarketRoleItem }

let nextDraftId = 0
function forgetDraft(scope: HostScope, kept?: RoleTemplateDraft) {
  if (!kept) return
  scope.useMarketplaceStore.setState((s) => ({
    roleDrafts: s.roleDrafts.filter((r) => r !== kept),
  }))
}

function freeSlug(source: string, roles: MarketRoleItem[]) {
  const taken = new Set(
    roles.filter((r) => r.origin === 'user').map((r) => r.name.split(':').pop()!.toLowerCase()),
  )
  const stem = (isRoleSlug(source) ? source : 'custom-role').slice(0, 54).replace(/[._-]+$/, '')
  if (!taken.has(stem.toLowerCase())) return stem
  let index = 2
  while (taken.has(stem.toLowerCase() + '-' + index)) index++
  return stem + '-' + index
}

async function refreshRoles(scope: HostScope) {
  await Promise.all([
    scope.useMarketplaceStore.getState().loadCommandsAndRoles(),
    loadKettuRoles(scope.hostId, { refresh: true }),
  ])
}

/** A new, independent template. Only user-reviewable instructions cross from the Bot. */
export function SaveBotTemplate({
  name,
  handle,
  body,
  roles,
  close,
}: {
  name: string
  handle: string
  body: string
  roles: MarketRoleItem[]
  close: () => void
}) {
  const scope = useHostScope()
  const { t } = useTranslation('settings')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [editor] = useState<Editor>(() => ({
    kind: 'bot',
    initial: { ...blank, slug: freeSlug(handle, roles), title: name, body },
  }))
  async function save(draft: RoleDraft) {
    if (busy) return
    setBusy(true)
    setError('')
    try {
      await scope.request('roles.save', draft)
      await refreshRoles(scope)
      toast(t('roles.toast.created'))
      close()
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <RoleEditor
      editor={editor}
      roles={roles}
      busy={busy}
      error={error}
      close={close}
      save={(draft) => void save(draft)}
    />
  )
}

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
  const start = (template?: Template) => {
    setError('')
    select({
      kind: 'new',
      initial: template
        ? {
            ...blank,
            slug: freeSlug(template === 'reviewer' ? 'code-reviewer' : template, data.roles),
            title: t(`roles.templates.${template}.title`),
            description: t(`roles.templates.${template}.description`),
            body: t(`roles.templates.${template}.instructions`),
          }
        : { ...blank, slug: freeSlug('custom-role', data.roles) },
    })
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
      if (copy) {
        const enabled = scope.useSettingsStore.getState().settings.marketplace
        const included = (kind: 'skills' | 'mcp') =>
          source.needs[kind].filter((name) =>
            enabled[kind].some((tool) => tool.on && tool.name === name),
          )
        const needs = { skills: included('skills'), mcp: included('mcp') }
        select({
          kind: 'copy',
          initial: {
            ...source,
            needs,
            version: undefined,
            slug: freeSlug(source.slug, data.roles),
          },
        })
      } else select({ kind: 'edit', initial: source })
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
        <DropdownMenu>
          <DropdownMenuTrigger disabled={busy} render={<Button variant="outline" size="sm" />}>
            {t('roles.actions.new')}
            <Icon icon={ArrowDown01Icon} size={14} />
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end">
            <DropdownMenuItem onClick={() => start()}>{t('roles.actions.blank')}</DropdownMenuItem>
            <DropdownMenuSeparator />
            {templates.map((key) => (
              <DropdownMenuItem key={key} onClick={() => start(key)}>
                <span className="min-w-0">
                  <span className="block">{t(`roles.templates.${key}.title`)}</span>
                  <span className="block text-small text-secondary">
                    {t(`roles.templates.${key}.description`)}
                  </span>
                </span>
              </DropdownMenuItem>
            ))}
          </DropdownMenuContent>
        </DropdownMenu>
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

function RoleEditor({
  editor,
  roles,
  busy,
  error,
  close,
  save,
}: {
  editor: Editor
  roles: MarketRoleItem[]
  busy: boolean
  error: string
  close: () => void
  save: (draft: RoleDraft) => void
}) {
  const { t } = useTranslation(['settings', 'common'])
  const scope = useHostScope()
  const { useSettingsStore, useAgentsStore } = scope
  const agents = useAgentsStore((s) => s.byId)
  const order = useAgentsStore((s) => s.order)
  const installed = useSettingsStore((s) => s.settings.marketplace)
  const [draft, set] = useState(editor.kept?.value ?? editor.initial)
  const [automaticId, setAutomaticId] = useState(
    editor.kept?.automaticId ?? (editor.kind === 'new' && !editor.initial.title),
  )
  const [discard, confirm] = useState(false)
  const [query, filter] = useState('')
  const editing = editor.kind === 'edit'
  const replaced =
    editing &&
    !roles.some(
      (r) =>
        r.origin === 'user' &&
        r.name.split(':').pop() === editor.initial.slug &&
        r.version === editor.initial.version,
    )
  const copyId = replaced
    ? freeSlug(editor.initial.slug.slice(0, 48).replace(/[._-]+$/, '') + '-copy', roles)
    : null
  const changed = JSON.stringify(editor.initial) !== JSON.stringify(draft)
  const keep = () => {
    const kept: RoleTemplateDraft = {
      id: editor.kept?.id ?? ++nextDraftId,
      primary: useWebHostStore.getState().host?.id ?? null,
      kind: editor.kind,
      initial: editor.initial,
      value: draft,
      automaticId,
    }
    scope.useMarketplaceStore.setState((s) => ({
      roleDrafts: [kept, ...s.roleDrafts.filter((d) => d !== editor.kept)],
    }))
    close()
    closeSettings()
    toast(t('roles.library.kept'), undefined, { tone: 'info' })
  }
  const leave = () => {
    if (!busy) {
      if (changed || editor.kept) confirm(true)
      else close()
    }
  }
  const taken =
    !editing &&
    roles.some(
      (r) =>
        r.origin === 'user' && r.name.split(':').pop()?.toLowerCase() === draft.slug.toLowerCase(),
    )
  const invalid = !isRoleSlug(draft.slug)
  const tooLarge = new TextEncoder().encode(draft.body).length > 32768
  const disabled =
    busy ||
    !draft.title.trim() ||
    !draft.body.trim() ||
    invalid ||
    tooLarge ||
    taken ||
    (editing && !changed)
  const field = 'grid min-w-0 gap-1.5 text-small font-medium'
  const agent = draft.suggests.agent ?? ''
  return (
    <Dialog
      open
      onOpenChange={(next) => {
        if (!next) leave()
      }}
    >
      <DialogContent
        forceOverlay
        showCloseButton={false}
        className="flex max-h-[90dvh] flex-col gap-3 sm:max-w-xl"
      >
        <div className="shrink-0">
          <DialogTitle>
            {t(
              editor.kind === 'copy'
                ? 'roles.editor.copyTitle'
                : editing
                  ? 'roles.editor.editTitle'
                  : 'roles.editor.newTitle',
            )}
          </DialogTitle>
          <DialogDescription className="mt-1">
            {t(
              editor.kind === 'bot'
                ? 'roles.editor.botHint'
                : editor.kind === 'copy'
                  ? 'roles.library.copyHint'
                  : 'roles.editor.subtitle',
            )}
          </DialogDescription>
        </div>
        <div className="min-h-0 overflow-y-auto px-1 py-1">
          <fieldset className="grid min-w-0 gap-4" disabled={busy || discard}>
            <label className={field}>
              {t('roles.editor.titleLabel')}
              <Input
                maxLength={100}
                value={draft.title}
                placeholder={t('roles.editor.titlePlaceholder')}
                onChange={(e) => {
                  const title = e.target.value
                  const label = title
                    .toLowerCase()
                    .replace(/[^a-z0-9]+/g, '-')
                    .replace(/^-|-$/g, '')
                  set({ ...draft, title, slug: automaticId ? freeSlug(label, roles) : draft.slug })
                }}
              />
            </label>
            <label className={field}>
              {t('roles.editor.descriptionLabel')}
              <Input
                maxLength={500}
                value={draft.description}
                placeholder={t('roles.editor.descriptionPlaceholder')}
                onChange={(e) => set({ ...draft, description: e.target.value })}
              />
            </label>
            <label className={field}>
              {t('roles.editor.instructionsLabel')}
              <Textarea
                className="min-h-32 resize-y font-normal"
                placeholder={t('roles.editor.instructionsPlaceholder')}
                value={draft.body}
                onChange={(e) => set({ ...draft, body: e.target.value })}
              />
            </label>

            <details>
              <summary className="cursor-pointer text-small font-medium">
                {t('roles.editor.advanced')}
              </summary>
              <div className="mt-3 grid gap-3">
                <p className="text-small text-secondary">{t('roles.editor.advancedHint')}</p>
                <label className={field}>
                  {t('roles.editor.slugLabel')}
                  <Input
                    maxLength={64}
                    value={copyId ?? draft.slug}
                    disabled={editing}
                    title={editing ? t('roles.library.locked') : undefined}
                    aria-invalid={invalid || taken}
                    placeholder={t('roles.editor.slugPlaceholder')}
                    onChange={(e) => {
                      setAutomaticId(false)
                      set({ ...draft, slug: e.target.value.trim() })
                    }}
                  />
                </label>
                <div className="grid gap-3 sm:grid-cols-3">
                  <label className={field}>
                    {t('roles.editor.agentLabel')}
                    <select
                      className="h-(--button-height) min-w-0 rounded-lg border border-input bg-card px-2 text-control"
                      value={agent}
                      onChange={(e) =>
                        set({ ...draft, suggests: e.target.value ? { agent: e.target.value } : {} })
                      }
                    >
                      <option value="">{t('roles.editor.followSession')}</option>
                      {agent && !order.some((id) => id === agent) && (
                        <option value={agent}>{agent}</option>
                      )}
                      {order.map((id) => (
                        <option key={id} value={id}>
                          {agents[id]?.name ?? id}
                        </option>
                      ))}
                    </select>
                  </label>
                  {(['model', 'effort'] as const).map((id) => (
                    <label key={id} className={field}>
                      {t(id === 'model' ? 'roles.editor.modelLabel' : 'roles.editor.effortLabel')}
                      <Input
                        maxLength={200}
                        value={draft.suggests[id] ?? ''}
                        placeholder={t(
                          id === 'model'
                            ? 'roles.editor.followAgentDefault'
                            : 'roles.editor.followModelDefault',
                        )}
                        onChange={(e) =>
                          set({ ...draft, suggests: { ...draft.suggests, [id]: e.target.value } })
                        }
                      />
                    </label>
                  ))}
                </div>
                <details>
                  <summary className="cursor-pointer text-small font-medium">
                    {t('roles.library.tools')} ·{' '}
                    {draft.needs.mcp.length + draft.needs.skills.length}
                  </summary>
                  <Input
                    type="search"
                    className="mt-2"
                    value={query}
                    onChange={(e) => filter(e.target.value)}
                    placeholder={t('roles.library.searchTools')}
                    aria-label={t('roles.library.searchTools')}
                  />
                  <div className="mt-2 grid gap-3 sm:grid-cols-2">
                    {(['mcp', 'skills'] as const).map((kind) => {
                      const live = installed[kind].filter((i) => i.on).map((i) => i.name)
                      const items = [...new Set([...editor.initial.needs[kind], ...live])].filter(
                        (i) => i.toLowerCase().includes(query.trim().toLowerCase()),
                      )
                      const chosen = draft.needs[kind]
                      return (
                        <fieldset className="min-w-0 text-small" key={kind}>
                          <legend className="mb-1 text-secondary">
                            {t(
                              kind === 'mcp' ? 'roles.editor.mcpLabel' : 'roles.editor.skillsLabel',
                            )}
                          </legend>
                          {!items.length && (
                            <p className="text-tertiary">{t('roles.library.noResult')}</p>
                          )}
                          {items.map((item) => {
                            const selected = chosen.includes(item)
                            const available = live.includes(item) || editing || selected
                            return (
                              <label
                                key={item}
                                className="flex items-center gap-1.5 py-1 wrap-anywhere"
                              >
                                <input
                                  type="checkbox"
                                  checked={selected}
                                  disabled={!available || (!selected && chosen.length >= 20)}
                                  onChange={() =>
                                    set({
                                      ...draft,
                                      needs: {
                                        ...draft.needs,
                                        [kind]: selected
                                          ? chosen.filter((n) => n !== item)
                                          : [...chosen, item],
                                      },
                                    })
                                  }
                                />
                                {item}
                              </label>
                            )
                          })}
                        </fieldset>
                      )
                    })}
                  </div>
                </details>
              </div>
            </details>
          </fieldset>
        </div>
        {copyId && (
          <p role="status" className="text-small text-secondary wrap-anywhere">
            {t('roles.library.replaced', { slug: copyId })}
          </p>
        )}
        {(invalid || taken) && (
          <p role="alert" className="text-small text-danger">
            {t(
              !draft.slug
                ? 'roles.editor.slugRequired'
                : invalid
                  ? 'roles.editor.slugInvalid'
                  : 'roles.editor.slugExists',
            )}
          </p>
        )}
        {(error || tooLarge) && (
          <p className="text-small text-danger wrap-anywhere" role="alert">
            {tooLarge ? t('roles.editor.tooLarge') : error}
          </p>
        )}
        <div className="flex shrink-0 flex-wrap items-center justify-end gap-2 border-t border-border pt-3">
          {discard ? (
            <>
              <p role="alert" className="basis-full text-small">
                {t('roles.library.discard')}
              </p>
              <Button
                variant="ghost"
                onClick={() => {
                  forgetDraft(scope, editor.kept)
                  close()
                }}
              >
                {t('roles.library.abandon')}
              </Button>
              <Button variant="outline" onClick={() => confirm(false)}>
                {t('roles.library.continue')}
              </Button>
              <Button onClick={keep}>{t('roles.library.keep')}</Button>
            </>
          ) : (
            <>
              <Button disabled={busy} variant="outline" onClick={leave}>
                {t('common:actions.cancel')}
              </Button>
              <Button
                disabled={disabled}
                onClick={() =>
                  save(copyId ? { ...draft, slug: copyId, version: undefined } : draft)
                }
              >
                {t(
                  busy
                    ? 'roles.editor.saving'
                    : copyId
                      ? 'roles.library.saveNew'
                      : editor.kind === 'copy'
                        ? 'roles.library.saveCopy'
                        : 'roles.editor.save',
                )}
              </Button>
            </>
          )}
        </div>
      </DialogContent>
    </Dialog>
  )
}
