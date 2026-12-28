// Commands live under Agents. The template library lives under Bots and Rooms.

import { loadKettuRoles } from '@renderer/stores/tutti-roles'
import { type ReactNode, lazy, Suspense, useEffect, useState } from 'react'
import { hostAt, errorMessage } from '@renderer/lib/host'
import type { MarketRoleItem } from '@shared/marketplace'
import { Folder01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Icon } from '@renderer/components/affect/app-shell'
import { isWeb } from '@renderer/lib/platform'
import { useHostScope } from '@renderer/stores/host-scope'
import { useWebHostStore } from '@renderer/stores/web-host'
import { BlockLine } from './rows'
import { SetButton } from './controls'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { PlaceAction } from './places'
import './user-commands-roles.css'

function shortPath(file: string): string {
  return file.replace(/^\/Users\/[^/]+|^\/home\/[^/]+|^[A-Za-z]:\\Users\\[^\\]+/, '~')
}

export function CommandsFolderControl() {
  const { t } = useTranslation('settings')
  const scope = useHostScope()
  const data = scope.useMarketplaceStore((s) => s.commandsAndRoles)
  const [expanded, setExpanded] = useState(false)

  useEffect(() => {
    const store = scope.useMarketplaceStore.getState()
    if (!store.commandsAndRoles && !store.commandsAndRolesLoading) {
      store.visitAuxiliary({ installed: true })
    }
  }, [scope.useMarketplaceStore])

  const userCommands = (data?.commands ?? []).filter((item) => item.origin === 'user')
  return (
    <div className="k-user-cr">
      <div className="k-user-cr__bar">
        <span className="k-fact">
          {userCommands.length > 0
            ? t('agents.commandsAndRoles.commandsCount', { count: userCommands.length })
            : t('agents.commandsAndRoles.none')}
        </span>
        {userCommands.length > 0 && (
          <SetButton variant="ghost" onClick={() => setExpanded((prev) => !prev)}>
            {t(expanded ? 'agents.commandsAndRoles.hide' : 'agents.commandsAndRoles.show')}
          </SetButton>
        )}
        {data?.commandsDir && !isWeb && (
          <SetButton
            variant="ghost"
            icon={<Icon icon={Folder01Icon} size={13} />}
            onClick={() => void scope.api.showItem(data.commandsDir)}
          >
            {t('agents.commandsAndRoles.openFolder')}
          </SetButton>
        )}
      </div>
      {expanded && userCommands.length > 0 && (
        <div className="k-user-cr__list">
          {userCommands.map((cmd) => (
            <div key={cmd.name} className="k-user-cr__item">
              <div className="k-user-cr__text">
                <code>/{cmd.name}</code>
                <span>{cmd.description || shortPath(cmd.file)}</span>
              </div>
              {!isWeb && <PlaceAction path={cmd.file} icon />}
            </div>
          ))}
        </div>
      )}
    </div>
  )
}

const RoleLibrary = lazy(() => import('./role-library'))

export function RolesFolderControl({ text }: { text: ReactNode }) {
  const { t } = useTranslation(['settings', 'common'])
  const scope = useHostScope()
  const primary = useWebHostStore((s) => s.host?.id ?? null)
  const data = scope.useMarketplaceStore((s) => s.commandsAndRoles)
  const error = scope.useMarketplaceStore((s) => s.commandsAndRolesError)
  const [expanded, setExpanded] = useState(false)
  useEffect(() => {
    const store = scope.useMarketplaceStore.getState()
    if (!store.commandsAndRolesLoading) void store.loadCommandsAndRoles()
  }, [scope.useMarketplaceStore])
  const pending = <Skeleton className="my-2 h-14" />
  const retry = error ? (
    <div role="alert" className="flex flex-wrap items-center gap-2 text-small text-danger">
      <span className="wrap-anywhere">{error}</span>
      <SetButton onClick={() => void scope.useMarketplaceStore.getState().loadCommandsAndRoles()}>
        {t('common:actions.retry')}
      </SetButton>
    </div>
  ) : null
  if (!data)
    return (
      <>
        <BlockLine text={text} />
        {retry ?? pending}
      </>
    )
  if (data.roleEditing)
    return (
      <Suspense
        fallback={
          <>
            <BlockLine text={text} />
            {pending}
          </>
        }
      >
        {retry}
        <RoleLibrary
          text={text}
          key={JSON.stringify([primary, scope.hostId])}
          primary={primary}
          data={data}
        />
      </Suspense>
    )

  const userRoles = (data?.roles ?? []).filter((item) => item.origin === 'user')
  return (
    <>
      <BlockLine text={text} />
      <div className="k-user-cr">
        <div className="k-user-cr__bar">
          <span className="k-fact">
            {userRoles.length > 0
              ? t('agents.commandsAndRoles.rolesCount', { count: userRoles.length })
              : t('agents.commandsAndRoles.none')}
          </span>
          {userRoles.length > 0 && (
            <SetButton variant="ghost" onClick={() => setExpanded((prev) => !prev)}>
              {t(expanded ? 'agents.commandsAndRoles.hide' : 'agents.commandsAndRoles.show')}
            </SetButton>
          )}
          {data?.rolesDir && !isWeb && (
            <SetButton
              variant="ghost"
              icon={<Icon icon={Folder01Icon} size={13} />}
              onClick={() => void scope.api.showItem(data.rolesDir)}
            >
              {t('agents.commandsAndRoles.openFolder')}
            </SetButton>
          )}
        </div>
        {expanded && userRoles.length > 0 && (
          <div className="k-user-cr__list">
            {userRoles.map((role) => (
              <div key={role.name} className="k-user-cr__item">
                <div className="k-user-cr__text">
                  <b>{role.title}</b>
                  <span>{role.description || shortPath(role.file)}</span>
                </div>
                {role.version && role.needs && <RoleTools key={role.version} role={role} />}
                {!isWeb && <PlaceAction path={role.file} icon />}
              </div>
            ))}
          </div>
        )}
      </div>
    </>
  )
}

function RoleTools({ role }: { role: MarketRoleItem }) {
  const { t } = useTranslation('tasks')
  const scope = useHostScope()
  const installed = scope.useSettingsStore((s) => s.settings.marketplace)
  const [draft, setDraft] = useState(role.needs!)
  const [query, setQuery] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [open, setOpen] = useState(false)
  const save = async () => {
    if (busy || !role.version) return
    setBusy(true)
    try {
      await hostAt(scope.hostId, 'roles.updateTools', {
        name: role.name,
        version: role.version,
        ...draft,
      })
      await Promise.all([
        scope.useMarketplaceStore.getState().loadCommandsAndRoles(),
        loadKettuRoles(scope.hostId, { refresh: true }),
      ])
      setOpen(false)
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <div className="min-w-0">
      <SetButton
        variant="ghost"
        onClick={() => {
          setOpen(!open)
          setDraft(role.needs!)
          setQuery('')
          setError('')
        }}
      >
        {t('editor.roleDependencies')}
      </SetButton>
      {open && (
        <div className="grid max-w-64 gap-2 rounded-lg border border-(--border-subtle) bg-background p-2">
          <input
            className="min-w-0 rounded-md bg-subtle px-2 py-1 focus-visible:ring-2 focus-visible:ring-(--focus)"
            type="search"
            aria-label={t('editor.findTool')}
            placeholder={t('editor.findTool')}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          <div className="max-h-48 overflow-y-auto">
            {(['mcp', 'skills'] as const).map((kind) => {
              const on = installed[kind].filter((i) => i.on).map((i) => i.name)
              const names = [...new Set([...role.needs![kind], ...on])].filter((n) =>
                n.toLowerCase().includes(query.trim().toLowerCase()),
              )
              return (
                <fieldset key={kind} disabled={busy}>
                  <legend className="text-small text-secondary">
                    {t(kind === 'mcp' ? 'editor.mcpToolsLabel' : 'editor.skillsToolsLabel')}
                  </legend>
                  {!names.length && (
                    <span className="text-small text-tertiary">{t('editor.toolMissing')}</span>
                  )}
                  {names.map((n) => (
                    <label key={n} className="flex items-center gap-2 py-1 text-small">
                      <input
                        type="checkbox"
                        checked={draft[kind].includes(n)}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            [kind]: e.target.checked
                              ? [...draft[kind], n]
                              : draft[kind].filter((id) => id !== n),
                          })
                        }
                      />
                      <span className="break-all">
                        {n}
                        {!on.includes(n) && ' · ' + t('editor.toolMissing')}
                      </span>
                    </label>
                  ))}
                </fieldset>
              )
            })}
          </div>
          {error && (
            <span role="alert" className="text-small text-secondary">
              {error}
            </span>
          )}
          <div className="flex gap-2">
            <SetButton disabled={busy} onClick={() => setOpen(false)}>
              {t('editor.cancelTools')}
            </SetButton>
            <SetButton disabled={busy} onClick={() => void save()}>
              {t('editor.saveTools')}
            </SetButton>
          </div>
        </div>
      )}
    </div>
  )
}
