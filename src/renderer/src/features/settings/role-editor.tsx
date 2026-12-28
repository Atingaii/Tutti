import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { RoleDraft } from '@shared/agent-host'
import type { MarketRoleItem } from '@shared/marketplace'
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
import { useHostScope } from '@renderer/stores/host-scope'
import type { RoleTemplateDraft } from '@renderer/stores/marketplace'
import { useWebHostStore } from '@renderer/stores/web-host'
import { closeSettings } from '@renderer/stores/view'
import type { TemplateChoice } from '../bots/use-bot-template'
import {
  blank,
  forgetDraft,
  freeSlug,
  newTemplate,
  refreshRoles,
  type Editor,
  type TemplateFromBot,
} from './role-drafts'

let nextDraftId = 0

/** Only instructions enter from the Bot. The editor can suggest tools but never grants access. */
export function SaveBotTemplate({
  source,
  current,
  roles,
  close,
  onSaved,
}: {
  source: TemplateChoice | ({ kind: 'bot' } & TemplateFromBot)
  current?: TemplateFromBot
  roles: MarketRoleItem[]
  close: () => void
  onSaved?: (slug: string) => void
}) {
  const scope = useHostScope()
  const { t } = useTranslation('settings')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [editor] = useState<Editor>(() =>
    source.kind === 'bot'
      ? {
          kind: 'bot',
          initial: {
            ...blank,
            slug: freeSlug(source.handle, roles),
            title: source.name,
            body: source.body,
          },
        }
      : newTemplate(scope, roles, source),
  )
  async function save(draft: RoleDraft) {
    if (busy) return
    setBusy(true)
    setError('')
    try {
      await scope.request('roles.save', draft)
      await refreshRoles(scope)
      toast(t('roles.toast.created'))
      close()
      onSaved?.(draft.slug)
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <RoleEditor
      editor={editor}
      current={source.kind === 'blank' ? current : undefined}
      roles={roles}
      busy={busy}
      error={error}
      close={close}
      save={(draft) => void save(draft)}
    />
  )
}

export function RoleEditor({
  current,
  fromSettings,
  editor,
  roles,
  busy,
  error,
  close,
  save,
}: {
  editor: Editor
  current?: TemplateFromBot
  fromSettings?: boolean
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
    if (fromSettings) closeSettings()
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
            {current?.body.trim() && !draft.body && (
              <Button
                type="button"
                size="sm"
                className="justify-self-start"
                variant="outline"
                onClick={() => {
                  const fillTitle = !draft.title.trim() && current.name.trim()
                  set({
                    ...draft,
                    title: fillTitle ? current.name.trim() : draft.title,
                    slug: fillTitle && automaticId ? freeSlug(current.handle, roles) : draft.slug,
                    body: current.body,
                  })
                }}
              >
                {t('roles.editor.useCurrent')}
              </Button>
            )}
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
