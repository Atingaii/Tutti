import { useState } from 'react'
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
import { useHostScope } from '@renderer/stores/host-scope'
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
type Editor = { kind: 'new' | 'edit' | 'copy'; initial: RoleDraft }
type Selection = Editor | { kind: 'delete'; role: MarketRoleItem }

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

export default function RoleLibrary({ data }: { data: CommandsAndRolesResult }) {
  const { t } = useTranslation(['settings', 'common'])
  const scope = useHostScope()
  const [selection, select] = useState<Selection | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [filter, setFilter] = useState('')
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
        : blank,
    })
  }
  async function open(role: MarketRoleItem, copy: boolean) {
    if (busy) return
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
      } else return
      await Promise.all([
        scope.useMarketplaceStore.getState().loadCommandsAndRoles(),
        loadKettuRoles(scope.hostId, { refresh: true }),
      ])
      toast(
        t(
          item.kind === 'delete'
            ? 'roles.toast.deleted'
            : item.kind === 'edit'
              ? 'roles.toast.updated'
              : 'roles.toast.created',
        ),
      )
      select(null)
      setFilter('')
    } catch (e) {
      setError(errorMessage(e))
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
  return (
    <div className="mt-3 grid min-w-0 gap-4">
      <div className="flex flex-wrap items-center gap-2">
        {data.roles.length > 5 && (
          <Input
            type="search"
            className="min-w-28 flex-1"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
            placeholder={t('roles.library.search')}
            aria-label={t('roles.library.search')}
          />
        )}
        {!isWeb && (
          <SetButton variant="ghost" onClick={() => void scope.api.showItem(data.rolesDir)}>
            {t('roles.actions.openFolder')}
          </SetButton>
        )}
        <Button size="sm" disabled={busy} onClick={() => start()}>
          {t('roles.actions.new')}
        </Button>
      </div>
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
      {!needle && (
        <div className="grid gap-2">
          <p className="text-small text-secondary">{t('roles.library.newHint')}</p>
          <div className="flex flex-wrap gap-1.5">
            {templates.map((key) => (
              <Button
                variant="outline"
                size="sm"
                key={key}
                disabled={busy}
                title={t(`roles.templates.${key}.description`)}
                onClick={() => start(key)}
              >
                {t(`roles.templates.${key}.title`)}
              </Button>
            ))}
          </div>
        </div>
      )}
      {needle && !matches.length && (
        <p className="text-small text-secondary">{t('roles.library.noResult')}</p>
      )}
      {(['user', 'plugin'] as const).map((origin) => {
        const own = origin === 'user'
        const list = matches.filter((r) => r.origin === origin)
        if (!list.length) return null
        return (
          <section key={origin} className="min-w-0">
            <h3 className="text-ui font-medium">
              {t(own ? 'roles.groups.custom' : 'roles.groups.plugins')} · {list.length}
            </h3>
            {!own && (
              <p className="mt-1 text-small text-secondary">{t('roles.plugins.description')}</p>
            )}
            <div className="divide-y divide-border">
              {list.map((role) => (
                <div key={role.name} className="flex flex-wrap items-center gap-2 py-3">
                  <div className="min-w-40 flex-1 wrap-anywhere">
                    <div className="text-ui font-medium">{role.title}</div>
                    <p className="text-small text-secondary">
                      {[role.name, role.suggests, role.description].filter(Boolean).join(' · ')}
                    </p>
                    {role.needs?.skills.length ? (
                      <p className="text-small text-secondary">
                        {t('roles.needsSkills', { items: role.needs.skills.join(', ') })}
                      </p>
                    ) : null}
                    {role.needs?.mcp.length ? (
                      <p className="text-small text-secondary">
                        {t('roles.needsMcp', { items: role.needs.mcp.join(', ') })}
                      </p>
                    ) : null}
                  </div>
                  <div className="flex flex-wrap gap-1">
                    {own && (
                      <SetButton
                        size="sm"
                        disabled={busy || !role.version}
                        onClick={() => void open(role, false)}
                      >
                        {t('roles.actions.edit')}
                      </SetButton>
                    )}
                    <SetButton
                      size="sm"
                      disabled={busy}
                      variant="ghost"
                      onClick={() => void open(role, true)}
                    >
                      {t(own ? 'roles.library.copy' : 'roles.actions.copyAsCustom')}
                    </SetButton>
                    {own && (
                      <Button
                        size="sm"
                        disabled={busy || !role.version}
                        variant="ghost"
                        className="text-danger"
                        aria-label={t('roles.actions.deleteAria', { title: role.title })}
                        onClick={() => {
                          setError('')
                          select({ kind: 'delete', role })
                        }}
                      >
                        {t('roles.deleteConfirm.confirm')}
                      </Button>
                    )}
                  </div>
                </div>
              ))}
            </div>
          </section>
        )
      })}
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
  const { useSettingsStore, useAgentsStore } = useHostScope()
  const agents = useAgentsStore((s) => s.byId)
  const order = useAgentsStore((s) => s.order)
  const installed = useSettingsStore((s) => s.settings.marketplace)
  const [draft, set] = useState(editor.initial)
  const [discard, confirm] = useState(false)
  const [query, filter] = useState('')
  const editing = editor.kind === 'edit'
  const changed = JSON.stringify(editor.initial) !== JSON.stringify(draft)
  const leave = () => {
    if (!busy) {
      if (changed) confirm(true)
      else close()
    }
  }
  const taken =
    !editing &&
    roles.some(
      (r) =>
        r.origin === 'user' && r.name.split(':').pop()?.toLowerCase() === draft.slug.toLowerCase(),
    )
  const invalid = draft.slug !== '' && !isRoleSlug(draft.slug)
  const tooLarge = new TextEncoder().encode(draft.body).length > 32768
  const disabled =
    busy ||
    !draft.title.trim() ||
    !draft.body.trim() ||
    !draft.slug ||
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
            {t(editor.kind === 'copy' ? 'roles.library.copyHint' : 'roles.editor.subtitle')}
          </DialogDescription>
        </div>
        <div className="min-h-0 overflow-y-auto px-1 py-1">
          <fieldset className="grid min-w-0 gap-4" disabled={busy || discard}>
            <div className="grid gap-3 sm:grid-cols-2">
              <label className={field}>
                {t('roles.editor.titleLabel')}
                <Input
                  maxLength={100}
                  value={draft.title}
                  placeholder={t('roles.editor.titlePlaceholder')}
                  onChange={(e) => set({ ...draft, title: e.target.value })}
                />
              </label>
              <label className={field}>
                {t('roles.editor.slugLabel')}
                <Input
                  maxLength={64}
                  value={draft.slug}
                  disabled={editing}
                  title={editing ? t('roles.library.locked') : undefined}
                  aria-invalid={invalid || taken}
                  placeholder={t('roles.editor.slugPlaceholder')}
                  onChange={(e) => set({ ...draft, slug: e.target.value.trim() })}
                />
              </label>
            </div>
            {(invalid || taken) && (
              <p role="alert" className="text-small text-danger">
                {t(invalid ? 'roles.editor.slugInvalid' : 'roles.editor.slugExists')}
              </p>
            )}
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
                {t('roles.library.tools')} · {draft.needs.mcp.length + draft.needs.skills.length}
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
                  const items = [...new Set([...editor.initial.needs[kind], ...live])].filter((i) =>
                    i.toLowerCase().includes(query.trim().toLowerCase()),
                  )
                  const chosen = draft.needs[kind]
                  return (
                    <fieldset className="min-w-0 text-small" key={kind}>
                      <legend className="mb-1 text-secondary">
                        {t(kind === 'mcp' ? 'roles.editor.mcpLabel' : 'roles.editor.skillsLabel')}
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
          </fieldset>
        </div>
        {(error || tooLarge) && (
          <p className="text-small text-danger wrap-anywhere" role="alert">
            {tooLarge ? t('roles.editor.tooLarge') : error}
          </p>
        )}
        <div className="flex shrink-0 flex-wrap items-center justify-end gap-2 border-t border-border pt-3">
          {discard ? (
            <>
              <p role="alert" className="mr-auto text-small">
                {t('roles.library.discard')}
              </p>
              <Button variant="outline" onClick={() => confirm(false)}>
                {t('roles.library.continue')}
              </Button>
              <Button variant="destructive" onClick={close}>
                {t('roles.library.abandon')}
              </Button>
            </>
          ) : (
            <>
              <Button disabled={busy} variant="outline" onClick={leave}>
                {t('common:actions.cancel')}
              </Button>
              <Button disabled={disabled} onClick={() => save(draft)}>
                {t(
                  busy
                    ? 'roles.editor.saving'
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
