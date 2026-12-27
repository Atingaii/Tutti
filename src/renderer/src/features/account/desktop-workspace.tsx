import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react'
import { useTranslation } from 'react-i18next'
import { loadPlatformPrimitives } from '@shared/remote/primitives'
import { TUTTI_ORIGIN } from '@shared/remote/workspace'
import { newSession } from '@renderer/app/actions'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { Input } from '@renderer/components/ui/input'
import { Spinner } from '@renderer/components/ui/spinner'
import { addAccountConnections } from '@renderer/lib/host-connections'
import { useHostsStore } from '@renderer/stores/hosts'
import { useSettingsStore } from '@renderer/stores/settings'
import { closeSettings } from '@renderer/stores/view'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { WorkspaceError, type WorkspaceSnapshot } from '@renderer/web/workspace/api'
import { workspacePeers } from '@renderer/web/workspace/peers'
import {
  loadWorkspace,
  signIn,
  watchAccountLogin,
  WorkspaceSession,
} from '@renderer/web/workspace/session'
import { WorkspaceWorkbench } from '@renderer/web/workspace/workbench'

import { ProviderButtons } from '@renderer/web/workspace/social'
function Connected({ initial, version }: { initial: WorkspaceSnapshot; version: string }) {
  const client = useMemo(
    () => ({ kind: 'desktop', platform: window.tutti.platform, version }),
    [version],
  )
  const session = useMemo(() => new WorkspaceSession(initial, client), [initial, client])
  const { t } = useTranslation('web')
  useEffect(() => {
    useWorkspaceStore.setState({
      email: initial.account.email,
      displayName: initial.account.name || '',
      avatarUrl: initial.account.avatarUrl,
      desktopSignOut: () => session.signOut(),
    })
    return () =>
      useWorkspaceStore.setState({
        email: '',
        displayName: '',
        avatarUrl: undefined,
        desktopSignOut: null,
      })
  }, [initial, session])
  const [attempt, setAttempt] = useState(0)
  const [peers, setPeers] = useState<ReturnType<typeof workspacePeers>>()
  const [failed, setFailed] = useState(false)
  useEffect(() => {
    const abort = new AbortController()
    void session
      .deviceKey()
      .then((key) => {
        if (abort.signal.aborted) return
        const links = workspacePeers(null, session, key, client, initial.account.id, abort.signal)
        addAccountConnections(links.api(window.tutti.hosts), abort.signal)
        setPeers(links)
      })
      .catch(() => {
        if (!abort.signal.aborted) setFailed(true)
      })
    return () => abort.abort()
  }, [client, initial, session, attempt])
  const online = useHostsStore(
    (state) =>
      state.status?.hosts
        ?.filter(
          (host) => host.account === initial.account.id && host.connection.state === 'online',
        )
        .map((host) => host.clientId)
        .join(',') ?? '',
  )
  const connected = useMemo(() => new Set(online.split(',').filter(Boolean)), [online])
  const desktop = useMemo(
    () => ({
      async refresh(snapshot: WorkspaceSnapshot) {
        await peers?.reconcile(snapshot)
      },
      open(id: string) {
        const host = useHostsStore
          .getState()
          .status?.hosts?.find(
            (h) =>
              h.clientId === id &&
              h.account === initial.account.id &&
              h.connection.state === 'online',
          )
        if (!host) return
        useWorkspaceStore.setState({ settingsOpen: false })
        closeSettings()
        newSession(null, true, host.id)
      },
    }),
    [peers, initial],
  )
  if (failed)
    return (
      <Access
        loading={false}
        problem={t('workspace.errors.deviceKey')}
        retry={() => {
          setFailed(false)
          setAttempt((n) => n + 1)
        }}
      />
    )
  if (!peers) return <Access loading />
  return (
    <WorkspaceWorkbench
      initial={initial}
      session={session}
      target={null}
      preferredKey=""
      unavailable={false}
      desktop={desktop}
      desktopOnline={connected}
    />
  )
}

function Access({
  loading,
  problem,
  retry,
  retryLabel,
  login,
  connected,
}: {
  loading: boolean
  problem?: string
  retry?: () => void
  retryLabel?: string
  connected?: () => Promise<void>
  login?: (event: FormEvent<HTMLFormElement>) => void
}) {
  const { t } = useTranslation('web')
  const open = useWorkspaceStore((s) => s.settingsOpen)
  return (
    <Dialog
      open={open}
      onOpenChange={(settingsOpen) => useWorkspaceStore.setState({ settingsOpen })}
    >
      <DialogContent className="sm:max-w-sm">
        <DialogHeader>
          <DialogTitle>{t('workspace.account.title')}</DialogTitle>
          <DialogDescription>{t('workspace.auth.login')} · Tutti</DialogDescription>
        </DialogHeader>
        {problem && (
          <p className="text-sm text-destructive" role="alert">
            {problem}
          </p>
        )}
        {retry ? (
          <Button onClick={retry}>{retryLabel ?? t('workspace.auth.retry')}</Button>
        ) : login ? (
          <form className="grid gap-4" onSubmit={login}>
            <label className="grid gap-1.5 text-sm">
              {t('workspace.auth.identifier')}
              <Input name="identifier" autoComplete="username" required maxLength={254} autoFocus />
            </label>
            <label className="grid gap-1.5 text-sm">
              {t('workspace.auth.password')}
              <Input name="password" type="password" autoComplete="current-password" required />
            </label>
            <Button type="submit" disabled={loading}>
              {loading && <Spinner />}
              {t('workspace.auth.login')}
            </Button>
            <ProviderButtons disabled={loading} connected={connected} />
            <div className="flex justify-between text-sm text-primary">
              <a href={TUTTI_ORIGIN + '/register'} target="_blank" rel="noreferrer">
                {t('workspace.auth.register')}
              </a>
              <a href={TUTTI_ORIGIN + '/forgot-password'} target="_blank" rel="noreferrer">
                {t('workspace.auth.forgot')}
              </a>
            </div>
          </form>
        ) : (
          <Spinner aria-label={t('workspace.auth.loading')} />
        )}
      </DialogContent>
    </Dialog>
  )
}

// A missing profile also covers startup and network errors. Only publish a local identity
// when cloud access is off or the desktop has confirmed that no account is signed in.
function useLocalDesktop(local: boolean) {
  useEffect(() => {
    if (!local) return
    useWorkspaceStore.setState({ desktopLocal: true })
    return () => useWorkspaceStore.setState({ desktopLocal: false })
  }, [local])
}

export function DesktopWorkspace() {
  const enabled = useSettingsStore((state) => state.settings.cloud.enabled)
  const { t } = useTranslation('settings')
  const [error, setError] = useState('')
  useLocalDesktop(!enabled)
  if (enabled) return <WorkspaceAccount />
  return (
    <Access
      loading={false}
      problem={error || t('general.cloud.off')}
      retry={() => {
        void useSettingsStore
          .getState()
          .update({ cloud: { enabled: true } })
          .catch(() => setError(t('general.cloud.off')))
      }}
      retryLabel={t('general.cloud.name')}
    />
  )
}

function WorkspaceAccount() {
  const { t } = useTranslation('web')
  const [identity, setIdentity] = useState<{ initial: WorkspaceSnapshot; version: string } | null>()
  const [failed, setFailed] = useState(false)
  const [problem, setProblem] = useState('')
  const [pending, setPending] = useState(false)
  const load = useCallback(
    () =>
      loadWorkspace()
        .then(async (initial) => {
          setFailed(false)
          if (!initial) {
            setIdentity(null)
            return
          }
          const [info] = await Promise.all([window.tutti.app.getInfo(), loadPlatformPrimitives()])
          setIdentity({ initial, version: info.version })
        })
        .catch(() => setFailed(true)),
    [],
  )
  useLocalDesktop(identity === null && !pending && !failed)
  const signedIn = !!identity
  useEffect(() => {
    if (!signedIn) return watchAccountLogin(load)
    return undefined
  }, [load, signedIn])
  async function login(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (pending) return
    const data = new FormData(event.currentTarget)
    setPending(true)
    setProblem('')
    try {
      await signIn('login', {
        identifier: String(data.get('identifier')).trim(),
        password: String(data.get('password')),
      })
      if (!useSettingsStore.getState().settings.onboarding.done) {
        useWorkspaceStore.setState({ settingsOpen: false })
      }
      await load()
    } catch (error) {
      setProblem(
        t(
          error instanceof WorkspaceError && error.status === 401
            ? 'workspace.errors.invalidLogin'
            : error instanceof WorkspaceError && error.status === 429
              ? 'workspace.errors.rateLimited'
              : 'workspace.errors.request',
        ),
      )
    } finally {
      setPending(false)
    }
  }
  if (identity) return <Connected {...identity} />
  if (failed) return <Access loading={false} problem={t('workspace.errors.load')} retry={load} />
  return (
    <Access
      loading={pending || identity === undefined}
      problem={problem}
      connected={async () => {
        if (!useSettingsStore.getState().settings.onboarding.done)
          useWorkspaceStore.setState({ settingsOpen: false })
        await load()
      }}
      login={identity === null ? login : undefined}
    />
  )
}
