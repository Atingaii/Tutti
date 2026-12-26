import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import {
  lazy,
  Suspense,
  useCallback,
  useEffect,
  useEffectEvent,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
} from 'react'
import {
  CheckmarkCircle02Icon,
  MoreHorizontalIcon,
  Add01Icon,
  ComputerIcon,
  Copy01Icon,
  Logout01Icon,
} from '@hugeicons/core-free-icons'
import { HugeiconsIcon } from '@hugeicons/react'
import { useTranslation } from 'react-i18next'
import { Input } from '@renderer/components/ui/input'
import { Badge } from '@renderer/components/ui/badge'
import { Button, buttonVariants } from '@renderer/components/ui/button'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@renderer/components/ui/alert-dialog'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import {
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
} from '@renderer/components/ui/empty'
import { createPortal } from 'react-dom'
import { hostConnections } from '@renderer/lib/host-connections'
import { useHostsStore } from '@renderer/stores/hosts'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Spinner } from '@renderer/components/ui/spinner'
import { useSeconds } from '@renderer/lib/use-now'
import { readJson } from '@renderer/lib/storage'
import { closeSettings as closePreferences, useViewStore } from '@renderer/stores/view'
import { receiveProfile, useProfile } from '@renderer/stores/account-preferences'
import { useAutomaticAvatar } from './avatar'
import { ProfileControls, AccountAvatar } from './profile'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import {
  computerLabels,
  requestEmailCode,
  validUsername,
  workspaceWrite,
  WorkspaceError,
  type WorkspaceMachine,
  type WorkspaceSnapshot,
} from './api'
import type { WorkspacePreparation } from './prepare'
import { ComputerUpdateControl } from './computer-update'
import { ReleasedDevices } from './released-devices'
import { WorkspaceWarning } from './warning'
import { useProjectsStore } from '@renderer/stores/projects'
import type { WorkspaceStartup } from './startup'
import { WorkspaceWelcome } from './welcome'
import { computerPage, expiredSession, workspaceHome, type WorkspaceSession } from './session'

const Admin = lazy(async () => {
  const page = await import('./admin')
  return { default: page.Admin }
})

const AccountLoad = lazy(async () => ({
  default: (await import('@renderer/features/settings/workspace-load')).AccountLoad,
}))

type Presence = { kind: 'loading' | 'unknown' } | { kind: 'known'; online: ReadonlySet<string> }

type DialogState =
  | { kind: 'enroll'; existing: ReadonlySet<string> }
  | { kind: 'password' }
  | { kind: 'username' }
  | { kind: 'revoke'; machine: WorkspaceMachine }
type DeviceState = 'registering' | 'ready' | 'conflict' | 'failed'

export function WorkspaceWorkbench({
  initial,
  session,
  prepared,
  startup,
  target,
  preferredKey,
  unavailable,
  connect,
  desktop,
  desktopOnline,
}: {
  initial: WorkspaceSnapshot
  session: WorkspaceSession
  prepared?: WorkspacePreparation
  startup?: WorkspaceStartup
  target: string | null
  preferredKey: string
  unavailable: boolean
  desktopOnline?: ReadonlySet<string>
  desktop?: { refresh(snapshot: WorkspaceSnapshot): Promise<void>; open(id: string): void }
  connect?(root: HTMLElement, snapshot: WorkspaceSnapshot, machine: WorkspaceMachine): Promise<void>
}) {
  const { t } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const [adminOpen, setAdminOpen] = useState(false)
  const [snapshot, setSnapshot] = useState(initial)
  useEffect(() => {
    useWorkspaceStore.setState({
      displayName: snapshot.account.name ?? '',
      avatarUrl: snapshot.account.avatarUrl,
    })
  }, [snapshot.account.name, snapshot.account.avatarUrl])
  const initialOnline = useRef(prepared?.online)
  const initialDevice = useRef(prepared?.device)
  const [reported, setPresence] = useState<Presence>({ kind: 'loading' })
  const presence = useMemo<Presence>(
    () =>
      desktopOnline && reported.kind === 'known'
        ? { kind: 'known', online: desktopOnline }
        : reported,
    [desktopOnline, reported],
  )
  const connected = useEffectEvent(() => desktopOnline ?? new Set<string>())
  const [device, setDevice] = useState<DeviceState>('registering')
  const [listError, setListError] = useState(false)
  const [dialog, setDialog] = useState<DialogState | null>(null)
  const [signingOut, setSigningOut] = useState(false)
  const [signOutFailed, setSignOutFailed] = useState(false)
  const listRevision = useRef(0)
  const root = useRef<HTMLDivElement>(null)
  const launching = useRef(false)
  const [launchFailed, setLaunchFailed] = useState(false)
  const [joined, setJoined] = useState<string | null>(null)
  const [active, setActive] = useState<string | null>(null)
  const preferencesOpen = useViewStore((s) => s.settings.open)
  const managementTarget = useWorkspaceStore((s) => s.managementTarget)
  const [retrying, setRetrying] = useState(false)
  const retry = async () => {
    setRetrying(true)
    try {
      await hostConnections().retry()
    } catch {
      setListError(true)
    } finally {
      setRetrying(false)
    }
  }
  const settingsOpen = useWorkspaceStore((s) => s.settingsOpen)
  const computersOpen = useWorkspaceStore((s) => s.computersOpen)
  const [preferred] = useState(() => readJson<string | null>(preferredKey, null))
  const closeSettings = () => useWorkspaceStore.setState({ settingsOpen: false })
  useEffect(() => {
    receiveProfile(snapshot, active)
  }, [snapshot, active])
  useEffect(() => {
    const controller = new AbortController()
    if (active || desktop) {
      void import('./account-sync').then(({ startAccountSync }) => {
        if (!controller.signal.aborted) startAccountSync(controller.signal)
      })
    }
    return () => controller.abort()
  }, [active, desktop])
  useEffect(
    () => () => {
      if (useProfile.getState().profile?.session === initial.sessionId)
        useProfile.setState({ profile: null, incomplete: false })
    },
    [initial.sessionId],
  )
  const empty = snapshot.machines.length === 0
  const pending = snapshot.machines.some((m) => m.update?.state === 'pending')
  const polling =
    (!active && !desktop) ||
    settingsOpen ||
    !!managementTarget ||
    computersOpen ||
    dialog !== null ||
    pending
  const [dismissed, setDismissed] = useState<string[]>([])
  const updateComputer = useCallback(
    async (id: string, confirmed?: number) => {
      try {
        await session.updateComputer(id, confirmed)
        listRevision.current += 1
        setSnapshot((current) => ({
          ...current,
          machines: current.machines.map((m) =>
            m.id === id && m.update
              ? { ...m, update: { ...m.update, state: 'pending' as const } }
              : m,
          ),
        }))
      } catch (error) {
        if (expiredSession(error)) session.returnToLogin()
        throw error
      }
    },
    [session],
  )

  // Preserve the roster when a poll only changes preferences. Machine keys,
  // revisions and account changes must still reach the launcher and settings.
  const acceptSnapshot = (next: WorkspaceSnapshot) =>
    setSnapshot((current) => {
      if (current === next || JSON.stringify(current) === JSON.stringify(next)) return current
      if (JSON.stringify(current.machines) === JSON.stringify(next.machines))
        return { ...next, machines: current.machines }
      return next
    })
  async function refreshProfile() {
    const next = await session.snapshot()
    listRevision.current += 1
    acceptSnapshot(next)
  }
  useAutomaticAvatar(snapshot, refreshProfile)
  const updatePresence = useEffectEvent((next: WorkspaceSnapshot, online: ReadonlySet<string>) => {
    acceptSnapshot(next)
    setPresence((previous) =>
      previous.kind === 'known' &&
      previous.online.size === online.size &&
      [...online].every((id) => previous.online.has(id))
        ? previous
        : { kind: 'known', online },
    )
    if (dialog?.kind !== 'enroll') return
    const added = next.machines.find(({ id }) => online.has(id) && !dialog.existing.has(id))
    if (!added) return
    setDialog(null)
    if (!active && !desktop) {
      setJoined(added.id)
      closePreferences()
      closeSettings()
    }
  })
  const enroll = useCallback(() => {
    setDialog({ kind: 'enroll', existing: new Set(snapshot.machines.map((m) => m.id)) })
  }, [snapshot.machines])

  const computers = useMemo(() => {
    const labels = computerLabels(snapshot.machines)
    return snapshot.machines.map((machine) => {
      const { id } = machine
      const label = labels.get(id)!
      const status =
        presence.kind === 'known' ? (presence.online.has(id) ? 'online' : 'offline') : 'unknown'
      return { machine, label, status } as const
    })
  }, [snapshot.machines, presence])

  // The connected renderer has its own root. Share display data only while Settings needs it.
  useEffect(() => {
    if (!computersOpen) return
    useWorkspaceStore.setState({
      computers: {
        currentId: active,
        updates: Object.fromEntries(computers.map(({ machine }) => [machine.id, machine.update])),
        update: updateComputer,
        impact: (id) => session.updateImpact(id),
        current: computers.find(({ machine }) => machine.id === active)?.label ?? '',
        others: computers
          .filter(({ machine }) => machine.id !== active)
          .map(({ machine, label, status }) => ({
            id: machine.id,
            name: label,
            status,
            href: computerPage(machine.id),
          })),
        add: enroll,
      },
    })
  }, [active, computersOpen, computers, enroll, updateComputer, session])

  useEffect(() => {
    let mounted = true
    let first = !active && !desktop
    const stop = session.watch(
      async () => {
        const revision = listRevision.current
        const current = () => mounted && listRevision.current === revision
        let next: WorkspaceSnapshot
        try {
          next = first ? initial : await session.poll()
          first = false
          if (!current()) return
          setListError(false)
        } catch (error) {
          if (!mounted) return
          if (expiredSession(error)) session.returnToLogin()
          else if (current()) {
            setListError(true)
            setPresence({ kind: 'unknown' })
          }
          return
        }
        try {
          const pending = next === initial ? initialOnline.current : undefined
          initialOnline.current = undefined
          if (desktop) await desktop.refresh(next)
          const online = desktop
            ? connected()
            : await (pending ?? session.onlineMachines(next.machines))
          if (current()) updatePresence(next, online)
        } catch (error) {
          if (!mounted) return
          if (expiredSession(error)) session.returnToLogin()
          else if (current()) {
            acceptSnapshot(next)
            setPresence({ kind: 'unknown' })
          }
        }
      },
      desktop || polling ? {} : { interval: 60_000, immediate: false },
    )
    return () => {
      mounted = false
      stop()
    }
  }, [session, initial, active, polling, desktop])

  useEffect(() => {
    if (device !== 'registering') return
    let mounted = true
    const request = initialDevice.current ?? session.deviceKey()
    initialDevice.current = undefined
    void request.then(
      () => {
        if (mounted) setDevice('ready')
      },
      (error: unknown) => {
        if (!mounted) return
        if (expiredSession(error)) session.returnToLogin()
        else
          setDevice(error instanceof WorkspaceError && error.status === 409 ? 'conflict' : 'failed')
      },
    )
    return () => {
      mounted = false
    }
  }, [session, device])

  // A manual switch never silently sends the user to a different computer. For a normal
  // visit, only a host verified against this session's roster may be resumed.
  const online =
    presence.kind === 'known' ? snapshot.machines.filter((m) => presence.online.has(m.id)) : []
  const requested = joined ?? target
  const candidate =
    requested !== null
      ? online.find((m) => m.id === requested)
      : (online.find((m) => m.id === preferred) ?? online[0])
  const canOpen =
    !desktop &&
    !active &&
    !dialog &&
    !settingsOpen &&
    !preferencesOpen &&
    !signingOut &&
    (!unavailable || !!joined) &&
    !launchFailed
  const canLaunch = canOpen && !!candidate && device === 'ready'
  useEffect(() => {
    if (!connect || !canLaunch || !candidate || !root.current || launching.current) return
    // The renderer owns its own React root and host link for the rest of this document.
    launching.current = true
    void connect(root.current, snapshot, candidate).then(
      () => setActive(candidate.id),
      (error: unknown) => {
        if (expiredSession(error)) session.returnToLogin()
        else setLaunchFailed(true)
      },
    )
  }, [candidate, canLaunch, connect, session, snapshot])

  const notice = computers.find(
    ({ machine: { id, update }, status }) =>
      update &&
      update.state !== 'current' &&
      (!update.revision || update.revision >= update.target || update.state === 'failed') &&
      (status === 'online' || update.state === 'pending') &&
      !dismissed.includes(id + ':' + update.target),
  )
  // The welcome and connected shells have separate roots but share the same footer slot.
  useEffect(() => {
    const info = notice?.machine.update
    if (!notice || !info || settingsOpen || preferencesOpen || dialog) {
      useWorkspaceStore.setState({ updateNotice: null })
      return
    }
    const id = notice.machine.id
    useWorkspaceStore.setState({
      updateNotice: {
        id,
        name: notice.label,
        info,
        online: notice.status === 'online',
        request: () => updateComputer(id),
        dismiss: () => setDismissed((previous) => [...previous, id + ':' + info.target]),
      },
    })
    return () => useWorkspaceStore.setState({ updateNotice: null })
  }, [notice, settingsOpen, preferencesOpen, dialog, updateComputer])

  // A fast presence check can finish before device registration. Do not expose
  // a temporary composer between those two replies, or during the host handshake.
  const busy =
    canOpen &&
    !empty &&
    device !== 'failed' &&
    device !== 'conflict' &&
    (presence.kind === 'loading' || !!candidate)
  const welcomeMessage = (): string => {
    if (launchFailed) return t('workspace.errors.load')
    if (device === 'conflict') return t('workspace.errors.deviceKeyConflict')
    if (device === 'failed') return t('workspace.errors.deviceKey')
    if (listError || presence.kind === 'unknown') return t('workspace.errors.refresh')
    if (busy) return t('workspace.computers.connecting')
    if (unavailable || (target && !candidate)) return t('workspace.errors.computerUnavailable')
    if (empty) return t('workspace.computers.draftHint')
    return t(candidate ? 'workspace.computers.select' : 'workspace.computers.offlineHint')
  }

  const signOut = async (): Promise<void> => {
    setSigningOut(true)
    setSignOutFailed(false)
    try {
      await session.signOut()
      if (desktop) location.reload()
      else location.replace('/login')
    } catch {
      setSignOutFailed(true)
      setSigningOut(false)
    }
  }

  const revoke = async (machine: WorkspaceMachine): Promise<void> => {
    await session.revokeMachine(machine.id)
    if (active === machine.id) {
      location.replace(workspaceHome('computer-unavailable'))
      return
    }
    listRevision.current += 1
    setSnapshot((current) => ({
      ...current,
      machines: current.machines.filter(({ id }) => id !== machine.id),
    }))
    setDialog(null)
  }

  const management = (
    <div className="@container flex min-w-0 flex-col gap-7">
      {(snapshot.announcement || snapshot.maintenance) && (
        <WorkspaceWarning>
          {snapshot.maintenance && t('workspace.account.maintenance')} {snapshot.announcement}
        </WorkspaceWarning>
      )}
      <section className="flex min-w-0 flex-col gap-3">
        <h2 className="text-row font-semibold">{t('workspace.account.title')}</h2>
        <div className="rounded-xl bg-card shadow-card">
          <div className="flex flex-wrap items-center gap-3 px-4 py-3.5">
            <AccountAvatar account={snapshot.account} />
            <div className="min-w-0 grow basis-44">
              <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                <span className="text-row font-semibold wrap-anywhere">
                  {snapshot.account.name || snapshot.account.username || snapshot.account.email}
                </span>
                {!snapshot.needsEmailVerification && (
                  <span
                    role="status"
                    title={t('workspace.account.verifyDone')}
                    className="inline-flex items-center gap-1 text-small text-success"
                  >
                    <HugeiconsIcon
                      icon={CheckmarkCircle02Icon}
                      size={14}
                      strokeWidth={1.9}
                      aria-hidden
                    />
                    {t('workspace.account.verified')}
                  </span>
                )}
              </div>
              {(snapshot.account.name || snapshot.account.username) && (
                <p className="mt-0.5 text-meta wrap-anywhere text-muted-foreground">
                  {snapshot.account.email}
                </p>
              )}
            </div>
            <div className="flex w-full flex-wrap items-center gap-2 @lg:w-auto">
              {snapshot.admin && !window.tutti?.workspaceRequest && (
                <a
                  className={buttonVariants({ variant: 'outline', size: 'sm' })}
                  href="/admin"
                  onClick={(event) => {
                    if (
                      event.defaultPrevented ||
                      event.ctrlKey ||
                      event.metaKey ||
                      event.shiftKey ||
                      event.altKey ||
                      event.button !== 0
                    )
                      return
                    event.preventDefault()
                    setAdminOpen(true)
                  }}
                >
                  {t('workspace.account.admin')}
                </a>
              )}
              {!snapshot.needsPassword && !snapshot.account.username && (
                <Button
                  disabled={signingOut}
                  variant="outline"
                  size="sm"
                  onClick={() => setDialog({ kind: 'username' })}
                >
                  {t('workspace.account.setUsername')}
                </Button>
              )}
              {!snapshot.needsPassword && (
                <Button
                  disabled={signingOut}
                  variant="outline"
                  size="sm"
                  onClick={() => setDialog({ kind: 'password' })}
                >
                  {t('workspace.account.changePassword')}
                </Button>
              )}
              <Button
                disabled={signingOut}
                variant="ghost"
                size="sm"
                onClick={() => void signOut()}
              >
                {signingOut ? (
                  <Spinner data-icon="inline-start" />
                ) : (
                  <HugeiconsIcon
                    icon={Logout01Icon}
                    strokeWidth={1.9}
                    data-icon="inline-start"
                    aria-hidden
                  />
                )}
                {t('workspace.account.logout')}
              </Button>
            </div>
          </div>
          <ProfileControls snapshot={snapshot} refresh={refreshProfile} />
          {snapshot.needsEmailVerification && (
            <div className="border-t border-border px-4 py-3">
              <VerifyMailbox session={session} sessionId={snapshot.sessionId} />
            </div>
          )}
        </div>
        {signOutFailed && <WorkspaceWarning>{t('workspace.errors.logout')}</WorkspaceWarning>}
        {snapshot.admin && !desktop && adminOpen && (
          <Dialog
            open
            onOpenChange={(open) => {
              if (!open) setAdminOpen(false)
            }}
          >
            <DialogContent
              showCloseButton={false}
              className="h-dvh max-h-dvh w-screen max-w-none gap-0 overflow-hidden rounded-none p-0 sm:max-w-none phone:max-h-dvh"
            >
              <DialogTitle className="sr-only">{t('workspace.account.admin')}</DialogTitle>
              <Suspense
                fallback={
                  <div className="grid h-full place-items-center">
                    <Spinner />
                  </div>
                }
              >
                <Admin snapshot={snapshot} onBack={() => setAdminOpen(false)} />
              </Suspense>
            </DialogContent>
          </Dialog>
        )}
        {!window.tutti?.workspaceRequest && <ReleasedDevices snapshot={snapshot} />}
      </section>

      <section aria-labelledby="workspace-computers" className="flex flex-col gap-3">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <h2 id="workspace-computers" className="flex items-center gap-2 text-row font-semibold">
            {t('workspace.computers.title')}
            <span className="text-meta font-normal text-muted-foreground">
              {snapshot.machines.length}
            </span>
          </h2>
          <Button size="sm" disabled={signingOut} onClick={enroll}>
            <HugeiconsIcon
              icon={Add01Icon}
              strokeWidth={1.9}
              data-icon="inline-start"
              aria-hidden
            />
            {t('workspace.computers.add')}
          </Button>
        </div>
        {(!!snapshot.relays?.length || !!session.router.preferred) && (
          <RoutePicker session={session} snapshot={snapshot} />
        )}
        {unavailable && !active && (
          <WorkspaceWarning>{t('workspace.errors.computerUnavailable')}</WorkspaceWarning>
        )}
        {listError && <WorkspaceWarning>{t('workspace.errors.refresh')}</WorkspaceWarning>}
        {(device === 'conflict' || device === 'failed') && (
          <WorkspaceWarning>
            <p>
              {t(
                device === 'conflict'
                  ? 'workspace.errors.deviceKeyConflict'
                  : 'workspace.errors.deviceKey',
              )}
            </p>
            {device === 'failed' && (
              <Button
                variant="outline"
                size="sm"
                className="mt-2"
                onClick={() => setDevice('registering')}
              >
                {common('actions.retry')}
              </Button>
            )}
          </WorkspaceWarning>
        )}
        {snapshot.machines.length === 0 ? (
          <Empty className="min-h-44 border border-border bg-card shadow-card">
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <HugeiconsIcon icon={ComputerIcon} strokeWidth={1.9} aria-hidden />
              </EmptyMedia>
              <EmptyTitle>{t('workspace.computers.empty')}</EmptyTitle>
              <EmptyDescription>{t('workspace.computers.emptyDescription')}</EmptyDescription>
            </EmptyHeader>
          </Empty>
        ) : (
          <ul className="divide-y divide-border rounded-xl bg-card shadow-card">
            {computers.map(({ machine, label, status }) => {
              return (
                <li
                  key={machine.id}
                  className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-x-3 gap-y-2 px-4 py-3.5 @lg:grid-cols-[minmax(0,1fr)_auto_auto]"
                >
                  <div className="flex min-w-0 items-center gap-3">
                    <div className="grid size-8 shrink-0 place-items-center rounded-tile bg-subtle text-secondary">
                      <HugeiconsIcon icon={ComputerIcon} strokeWidth={1.9} size={17} aria-hidden />
                    </div>
                    <div className="min-w-0">
                      <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                        <p className="min-w-0 text-row font-medium wrap-anywhere">{label}</p>
                        {presence.kind === 'loading' ? (
                          <Skeleton className="h-4 w-12" />
                        ) : (
                          <span className="inline-flex items-center gap-1 text-small text-muted-foreground">
                            <span
                              aria-hidden
                              className={
                                status === 'online'
                                  ? 'size-1.5 rounded-full bg-success'
                                  : 'size-1.5 rounded-full bg-muted-foreground'
                              }
                            />
                            {t(`workspace.computers.${status}`)}
                          </span>
                        )}
                      </div>
                      {(active || desktop) && <ConnectionDetail id={machine.id} />}
                      {(!!snapshot.relays?.length ||
                        !!session.router.override(machine.relayId)) && (
                        <ConnectedRoute
                          session={session}
                          snapshot={snapshot}
                          host={machine.relayId}
                        />
                      )}
                      <ComputerUpdateControl
                        info={machine.update}
                        impact={() => session.updateImpact(machine.id)}
                        request={(target) => updateComputer(machine.id, target)}
                        computerName={machine.name}
                        online={status === 'online'}
                      />
                    </div>
                  </div>
                  <div className="col-span-2 row-start-2 min-w-0 empty:hidden @lg:col-span-1 @lg:col-start-2 @lg:row-start-1">
                    {(desktop || active) && status === 'online' && (
                      <Suspense fallback={null}>
                        <AccountLoad machine={active === machine.id ? null : machine.id} />
                      </Suspense>
                    )}
                  </div>
                  <div className="col-start-2 row-start-1 flex shrink-0 items-center gap-1 @lg:col-start-3">
                    {active === machine.id ? (
                      <Badge variant="secondary">{t('workspace.computers.current')}</Badge>
                    ) : device === 'ready' && !signingOut && status === 'online' ? (
                      desktop ? (
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={() => desktop.open(machine.id)}
                        >
                          {t('workspace.computers.open')}
                        </Button>
                      ) : (
                        <a
                          href={computerPage(machine.id)}
                          className={buttonVariants({ variant: 'outline', size: 'sm' })}
                        >
                          {t('workspace.computers.open')}
                        </a>
                      )
                    ) : (
                      <Button
                        size="sm"
                        variant="outline"
                        disabled={retrying || signingOut || device !== 'ready'}
                        onClick={() => void retry()}
                      >
                        {retrying ? <Spinner /> : common('actions.retry')}
                      </Button>
                    )}
                    <DropdownMenu>
                      <DropdownMenuTrigger
                        render={
                          <Button
                            variant="ghost"
                            size="icon-sm"
                            disabled={signingOut}
                            aria-label={t('workspace.computers.actions', { name: label })}
                          >
                            <HugeiconsIcon
                              icon={MoreHorizontalIcon}
                              strokeWidth={1.9}
                              size={16}
                              aria-hidden
                            />
                          </Button>
                        }
                      />
                      <DropdownMenuContent align="end">
                        <DropdownMenuItem
                          variant="destructive"
                          onClick={() =>
                            setDialog({ kind: 'revoke', machine: { ...machine, name: label } })
                          }
                        >
                          {t('workspace.computers.revoke')}
                        </DropdownMenuItem>
                      </DropdownMenuContent>
                    </DropdownMenu>
                  </div>
                </li>
              )
            })}
          </ul>
        )}
      </section>
    </div>
  )
  return (
    <>
      {managementTarget && createPortal(management, managementTarget)}
      {startup && <WorkspaceOpening startup={startup} active={!!active} busy={busy} />}
      {!desktop && <div className="h-full" ref={root} hidden={!active} />}
      {!active && !busy && !desktop && (
        <WorkspaceWelcome
          email={snapshot.account.email}
          displayName={snapshot.account.name}
          avatarUrl={snapshot.account.avatarUrl}
          empty={empty && device !== 'conflict'}
          busy={busy}
          message={welcomeMessage()}
          enroll={enroll}
          retry={launchFailed || device === 'failed' ? () => location.reload() : undefined}
        />
      )}
      <Dialog
        open={settingsOpen && !dialog && !managementTarget}
        onOpenChange={(open) => {
          if (!open && !signingOut) closeSettings()
        }}
      >
        <DialogContent className="max-h-[90dvh] overflow-y-auto sm:max-w-2xl">
          <DialogTitle className="sr-only">{t('workspace.account.title')}</DialogTitle>
          {management}
        </DialogContent>
      </Dialog>
      {(dialog?.kind === 'password' || dialog?.kind === 'username') && (
        <CredentialsDialog
          session={session}
          close={() => setDialog(null)}
          onUsernameSet={
            dialog.kind === 'username'
              ? (username) => {
                  listRevision.current += 1
                  setSnapshot((current) => ({
                    ...current,
                    account: { ...current.account, username },
                  }))
                }
              : undefined
          }
        />
      )}
      {dialog?.kind === 'enroll' && (
        <EnrollmentDialog session={session} close={() => setDialog(null)} />
      )}
      {dialog?.kind === 'revoke' && (
        <RevokeDialog
          machine={dialog.machine}
          session={session}
          revoke={revoke}
          close={() => setDialog(null)}
        />
      )}
    </>
  )
}

type EnrollmentState =
  | { kind: 'loading' | 'failed' }
  | ({ kind: 'ready' } & Awaited<ReturnType<WorkspaceSession['addMachine']>>)

function ConnectionDetail({ id }: { id: string }) {
  const { t } = useTranslation('web')
  const state = useHostsStore(
    (s) => s.status?.hosts?.find((h) => h.clientId === id)?.connection.state,
  )
  return state && state !== 'online' ? (
    <p className="mt-1 text-xs text-muted-foreground">
      {t(
        state === 'connecting'
          ? 'workspace.computers.connecting'
          : 'workspace.computers.offlineHint',
      )}
    </p>
  ) : null
}

function EnrollmentDialog({ session, close }: { session: WorkspaceSession; close(): void }) {
  const { t } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const [state, setState] = useState<EnrollmentState>({ kind: 'loading' })
  const [copy, setCopy] = useState<'copied' | 'failed' | null>(null)
  const now = useSeconds()
  const expired = state.kind === 'ready' && now >= state.expiresAt

  useEffect(() => {
    if (state.kind !== 'loading') return
    let mounted = true
    void session.addMachine().then(
      (enrollment) => {
        if (mounted) setState({ kind: 'ready', ...enrollment })
      },
      (error: unknown) => {
        if (!mounted) return
        if (expiredSession(error)) session.returnToLogin()
        else setState({ kind: 'failed' })
      },
    )
    return () => {
      mounted = false
    }
  }, [session, state.kind])

  const copyCommand = async (command: string): Promise<void> => {
    try {
      await navigator.clipboard.writeText(command)
      setCopy('copied')
    } catch {
      setCopy('failed')
    }
  }

  const regenerate = (): void => {
    setCopy(null)
    setState({ kind: 'loading' })
  }

  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open) close()
      }}
    >
      <DialogContent showCloseButton={false} className="sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>{t('workspace.computers.add')}</DialogTitle>
          <DialogDescription>{t('workspace.enroll.instructions')}</DialogDescription>
        </DialogHeader>
        {state.kind === 'loading' && (
          <div role="status">
            <span className="sr-only">{common('loading')}</span>
            <Skeleton className="h-10 w-full" />
          </div>
        )}
        {state.kind === 'failed' && (
          <WorkspaceWarning>{t('workspace.errors.enroll')}</WorkspaceWarning>
        )}
        {expired && <WorkspaceWarning>{t('workspace.enroll.expired')}</WorkspaceWarning>}
        {state.kind === 'ready' && !expired && (
          <div className="flex min-w-0 flex-col gap-2">
            <pre className="overflow-x-auto rounded-lg bg-code-block p-3 text-code-sm select-all">
              <code>{state.command}</code>
            </pre>
            <p className="text-hint text-secondary">
              {t('workspace.enroll.expiresAt', {
                time: new Intl.DateTimeFormat(document.documentElement.lang, {
                  timeStyle: 'short',
                }).format(state.expiresAt),
              })}
            </p>
            {copy === 'failed' && <WorkspaceWarning>{t('workspace.errors.copy')}</WorkspaceWarning>}
          </div>
        )}
        <DialogFooter>
          <Button variant="outline" onClick={close}>
            {common('actions.close')}
          </Button>
          {(state.kind === 'failed' || expired) && (
            <Button onClick={regenerate}>{t('workspace.enroll.new')}</Button>
          )}
          {state.kind === 'ready' && !expired && (
            <Button onClick={() => void copyCommand(state.command)}>
              <HugeiconsIcon
                icon={Copy01Icon}
                strokeWidth={1.9}
                data-icon="inline-start"
                aria-hidden
              />
              <span aria-live="polite">
                {copy === 'copied' ? common('actions.copied') : common('actions.copyCommand')}
              </span>
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

function RevokeDialog({
  machine,
  session,
  revoke,
  close,
}: {
  machine: WorkspaceMachine
  session: WorkspaceSession
  revoke(machine: WorkspaceMachine): Promise<void>
  close(): void
}) {
  const { t } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  const confirm = async (): Promise<void> => {
    setBusy(true)
    setFailed(false)
    try {
      await revoke(machine)
    } catch (error) {
      if (expiredSession(error)) session.returnToLogin()
      else {
        setBusy(false)
        setFailed(true)
      }
    }
  }
  return (
    <AlertDialog
      open
      onOpenChange={(open) => {
        if (!open && !busy) close()
      }}
    >
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>{t('workspace.revoke.title', { name: machine.name })}</AlertDialogTitle>
          <AlertDialogDescription>{t('workspace.revoke.description')}</AlertDialogDescription>
        </AlertDialogHeader>
        {failed && <WorkspaceWarning>{t('workspace.errors.revoke')}</WorkspaceWarning>}
        <AlertDialogFooter>
          <AlertDialogCancel disabled={busy}>{common('actions.cancel')}</AlertDialogCancel>
          <AlertDialogAction variant="destructive" disabled={busy} onClick={() => void confirm()}>
            {busy && <Spinner data-icon="inline-start" />}
            {t('workspace.computers.revoke')}
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  )
}

function VerifyMailbox({ session, sessionId }: { session: WorkspaceSession; sessionId: string }) {
  const { t, i18n } = useTranslation('web')
  const [challenge, setChallenge] = useState<{ id: string; resendAt: number } | null>(null)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const now = useSeconds()
  const remaining = challenge ? Math.max(0, Math.ceil((challenge.resendAt - now) / 1000)) : 0

  async function verify(code?: string) {
    if (busy) return
    setBusy(true)
    setError(null)
    try {
      if (challenge && code !== undefined) {
        await workspaceWrite(
          '/verify-email',
          'POST',
          { challengeId: challenge.id, code },
          sessionId,
        )
        setDone(true)
      } else {
        const id = await requestEmailCode({ purpose: 'verify', sessionId }, i18n.language)
        setChallenge({ id, resendAt: Date.now() + 60000 })
      }
    } catch (cause) {
      if (expiredSession(cause)) session.returnToLogin()
      else if (cause instanceof WorkspaceError && cause.status === 429)
        setError(t('workspace.errors.rateLimited'))
      else if (cause instanceof WorkspaceError && cause.status === 422)
        setError(t('workspace.errors.invalidCode'))
      else setError(t('workspace.errors.request'))
    } finally {
      setBusy(false)
    }
  }
  if (done)
    return (
      <p role="status" className="text-sm text-muted-foreground">
        {t('workspace.account.verifyDone')}
      </p>
    )
  return (
    <div className="flex flex-col gap-2 rounded-lg border p-3">
      <p className="text-sm text-muted-foreground">
        {challenge ? t('workspace.account.verifySent') : t('workspace.account.verifyHint')}
      </p>
      {challenge && (
        <form
          key={challenge.id}
          className="flex gap-2"
          onSubmit={(event) => {
            event.preventDefault()
            void verify(String(new FormData(event.currentTarget).get('code') ?? '').trim())
          }}
        >
          <Input
            name="code"
            aria-label={t('workspace.auth.code')}
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]{6}"
            maxLength={6}
            required
            placeholder={t('workspace.auth.codeHint')}
            disabled={busy}
          />
          <Button type="submit" disabled={busy}>
            {t('workspace.account.confirm')}
          </Button>
        </form>
      )}
      <Button
        type="button"
        className="self-start"
        variant={challenge ? 'link' : 'outline'}
        disabled={busy || remaining > 0}
        onClick={() => void verify()}
      >
        {busy
          ? t('workspace.auth.pending')
          : remaining
            ? t('workspace.auth.countdown', { seconds: remaining })
            : challenge
              ? t('workspace.auth.requestAgain')
              : t('workspace.account.verify')}
      </Button>
      {error && <WorkspaceWarning>{error}</WorkspaceWarning>}
    </div>
  )
}

function CredentialsDialog({
  session,
  close,
  onUsernameSet,
}: {
  session: WorkspaceSession
  close(): void
  onUsernameSet?: (username: string) => void
}) {
  const { t } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(false)
  const [problem, setProblem] = useState<string | null>(null)
  const title = onUsernameSet
    ? t('workspace.account.setUsername')
    : t('workspace.account.changePassword')

  const submit = async (data: FormData): Promise<void> => {
    if (busy) return
    setBusy(true)
    setProblem(null)
    try {
      const currentPassword = String(data.get('currentPassword'))
      if (onUsernameSet) {
        const username = String(data.get('username')).trim()
        if (!validUsername(username)) {
          setProblem(t('workspace.errors.invalidUsername'))
          return
        }
        await session.setUsername(currentPassword, username)
        onUsernameSet(username)
      } else {
        await session.changePassword(currentPassword, String(data.get('password')))
      }
      setDone(true)
    } catch (error) {
      if (expiredSession(error)) return session.returnToLogin()
      const status = error instanceof WorkspaceError ? error.status : null
      if (status === 403) setProblem(t('workspace.account.incorrect'))
      else if (status === 409 && onUsernameSet)
        setProblem(
          error instanceof WorkspaceError && error.code === 'username_set'
            ? t('workspace.account.usernameSet')
            : t('workspace.errors.usernameTaken'),
        )
      else if (status === 400)
        setProblem(
          onUsernameSet ? t('workspace.errors.invalidUsername') : t('workspace.account.invalid'),
        )
      else if (status === 429) setProblem(t('workspace.errors.rateLimited'))
      else setProblem(t('workspace.errors.request'))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Dialog
      open
      onOpenChange={(open) => {
        if (!open && !busy) close()
      }}
    >
      <DialogContent showCloseButton={false}>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>
            {onUsernameSet
              ? done
                ? t('workspace.account.usernameSet')
                : t('workspace.account.usernameInfo')
              : done
                ? t('workspace.account.changed')
                : t('workspace.account.consequences')}
          </DialogDescription>
        </DialogHeader>
        {done ? (
          <Button onClick={close}>{common('actions.close')}</Button>
        ) : (
          <form
            className="flex flex-col gap-4"
            onSubmit={(event) => {
              event.preventDefault()
              void submit(new FormData(event.currentTarget))
            }}
          >
            {onUsernameSet && (
              <label className="flex flex-col gap-2">
                {t('workspace.auth.username')}
                <Input
                  name="username"
                  autoComplete="username"
                  placeholder={t('workspace.auth.usernameHint')}
                  autoCapitalize="none"
                  spellCheck={false}
                  maxLength={24}
                  required
                  disabled={busy}
                />
              </label>
            )}
            <label className="flex flex-col gap-2">
              {t('workspace.account.current')}
              <Input
                type="password"
                name="currentPassword"
                autoComplete="current-password"
                required
                disabled={busy}
              />
            </label>
            {!onUsernameSet && (
              <label className="flex flex-col gap-2">
                {t('workspace.account.new')}
                <Input
                  type="password"
                  name="password"
                  autoComplete="new-password"
                  placeholder={t('workspace.auth.minimum')}
                  minLength={8}
                  required
                  disabled={busy}
                />
              </label>
            )}
            {problem && <WorkspaceWarning>{problem}</WorkspaceWarning>}
            <DialogFooter>
              <Button type="button" variant="outline" onClick={close} disabled={busy}>
                {common('actions.cancel')}
              </Button>
              <Button type="submit" disabled={busy}>
                {busy && <Spinner data-icon="inline-start" />}
                {title}
              </Button>
            </DialogFooter>
          </form>
        )}
      </DialogContent>
    </Dialog>
  )
}

function RoutePicker({
  session,
  snapshot,
  host,
}: {
  session: WorkspaceSession
  snapshot: WorkspaceSnapshot
  host?: string
}) {
  const { t } = useTranslation('web')
  const router = session.router
  useSyncExternalStore(router.subscribe, router.version)
  const [checking, setChecking] = useState(false)
  const chosen = host ? router.override(host) : router.preferred
  const name = (id: string) =>
    id === 'main'
      ? t('workspace.routing.primary')
      : (snapshot.relays?.find((n) => n.id === id)?.name ?? t('workspace.routing.unavailable'))
  const options = [
    { id: 'main', name: name('main'), url: router.primary, online: true },
    ...(snapshot.relays ?? []),
  ]
  const ids = options.map((o) => o.id)
  const ordered = chosen.startsWith('order:')
  const stored = ordered ? chosen.slice(6).split(',') : []
  const order = Array.from(new Set([...stored.filter((id) => ids.includes(id)), ...ids]))
  const move = (idx: number) => {
    if (!idx) return
    const next = order.slice()
    next.splice(idx - 1, 0, ...next.splice(idx, 1))
    router.select('order:' + next.join(','), host)
  }
  const tKey = chosen.startsWith('fixed:')
    ? 'fixedHint'
    : ordered
      ? 'orderHint'
      : chosen === 'auto' || !chosen
        ? 'hint'
        : 'preferHint'
  return (
    <div className={host ? 'mt-2 space-y-2' : 'space-y-2 rounded-xl border border-border p-3'}>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="text-ui font-medium">
          {t(host ? 'workspace.routing.override' : 'workspace.routing.label')}
        </span>
        <Button
          variant="outline"
          size="sm"
          disabled={checking}
          onClick={() => {
            setChecking(true)
            void router.measure(true).finally(() => setChecking(false))
          }}
        >
          {checking ? '…' : t('workspace.routing.check')}
        </Button>
      </div>
      <select
        aria-label={t(host ? 'workspace.routing.override' : 'workspace.routing.label')}
        className="w-full min-w-0 truncate rounded-lg border border-border bg-card px-2 py-1.5 text-small"
        value={ordered ? 'order' : chosen}
        onChange={(e) =>
          router.select(
            e.target.value === 'order' ? 'order:' + order.join(',') : e.target.value,
            host,
          )
        }
      >
        {host && <option value="">{t('workspace.routing.inherit')}</option>}
        <option value={host ? 'auto' : ''}>{t('workspace.routing.auto')}</option>
        <option value="order">{t('workspace.routing.order')}</option>
        {chosen &&
          chosen !== 'auto' &&
          !ordered &&
          !ids.includes(chosen.replace(/^fixed:/, '')) && (
            <option value={chosen} disabled>
              {t('workspace.routing.unavailable')}
            </option>
          )}
        {(['prefer', 'fixed'] as const).map((mode) => (
          <optgroup key={mode} label={t(`workspace.routing.${mode}`)}>
            {options.map((o) => (
              <option key={o.id} value={mode === 'fixed' ? 'fixed:' + o.id : o.id}>
                {t(`workspace.routing.${mode}`)} · {o.name}
                {!o.online ? ' · ' + t('workspace.routing.offline') : ''}
              </option>
            ))}
          </optgroup>
        ))}
      </select>
      {(!host || chosen) && (
        <p className="text-small text-secondary">{t(`workspace.routing.${tKey}`)}</p>
      )}
      {(ordered || host) && (
        <div className="space-y-1">
          {order.map((id, i) => {
            const item = options.find((o) => o.id === id)!
            const latency = router.latency(item.url)
            const plan = host ? router.plan(host).find((n) => n.id === id) : undefined
            return (
              <div key={id} className="flex flex-wrap items-center gap-2 text-small">
                <span className="min-w-0 flex-1 truncate">
                  {ordered ? String(i + 1) + ' · ' : ''}
                  {name(id)}
                </span>
                <span className="text-secondary tabular-nums">
                  {latency ?? '—'}
                  {host ? ' + ' + (plan?.rtt ?? '—') : ''} ms
                </span>
                {ordered && (
                  <Button
                    variant="outline"
                    size="sm"
                    disabled={i === 0}
                    aria-label={t('workspace.routing.up') + ' ' + name(id)}
                    onClick={() => move(i)}
                  >
                    ↑
                  </Button>
                )}
              </div>
            )
          })}
          {host && <p className="text-small text-secondary">{t('workspace.routing.legs')}</p>}
        </div>
      )}
      {!ordered && !host && (
        <div className="flex flex-wrap gap-x-3 gap-y-1 text-small text-secondary">
          {options.map((o) => (
            <span className="truncate" key={o.id}>
              {o.name} · {router.latency(o.url) ?? '—'} ms
            </span>
          ))}
        </div>
      )}
    </div>
  )
}

function ConnectedRoute({
  session,
  snapshot,
  host,
}: {
  session: WorkspaceSession
  snapshot: WorkspaceSnapshot
  host: string
}) {
  const { t } = useTranslation('web')
  const { router } = session
  useSyncExternalStore(router.subscribe, router.version)
  const route = router.selected(host)
  const policy = router.policy(host)
  const current =
    route?.url === router.primary ? 'main' : snapshot.relays?.find((n) => n.url === route?.url)?.id
  const first = policy.startsWith('order:') ? policy.slice(6).split(',')[0] : policy
  const backup = !!route && !!first && !policy.startsWith('fixed:') && current !== first
  const show = (url: string) =>
    url === router.primary
      ? t('workspace.routing.primary')
      : (snapshot.relays?.find((n) => n.url === url)?.name ?? t('workspace.routing.unavailable'))
  const [open, setOpen] = useState(false)
  return (
    <>
      <button
        type="button"
        className="block max-w-full truncate text-left text-small text-secondary hover:underline"
        onClick={() => setOpen(true)}
      >
        {route
          ? show(route.url) + ' · ' + (route.rtt ?? '—') + ' ms'
          : t('workspace.routing.label')}
        {backup ? ' · ' + t('workspace.routing.backup') : ''} ›
      </button>
      {open && (
        <Dialog open onOpenChange={setOpen}>
          <DialogContent className="max-h-[85dvh] overflow-y-auto">
            <DialogHeader>
              <DialogTitle>
                {snapshot.machines.find((m) => m.relayId === host)?.name} ·{' '}
                {t('workspace.routing.label')}
              </DialogTitle>
              <DialogDescription>
                {route
                  ? show(route.url) +
                    ' · ' +
                    t('workspace.routing.roundTrip') +
                    ' ' +
                    (route.rtt ?? '—') +
                    ' ms · ' +
                    t('workspace.routing.joined') +
                    ' ' +
                    route.ms +
                    ' ms'
                  : t('workspace.routing.inactive')}
              </DialogDescription>
            </DialogHeader>
            <RoutePicker session={session} snapshot={snapshot} host={host} />
            <div className="space-y-1 border-t border-border pt-3">
              <p className="text-ui font-medium">{t('workspace.routing.history')}</p>
              {router.events(host).map((event, i) => (
                <div className="flex gap-2 text-small text-secondary" key={i}>
                  <span className="tabular-nums">{new Date(event.at).toLocaleTimeString()}</span>
                  <span className="min-w-0 flex-1 truncate">{show(event.url)}</span>
                  <span>{t(`workspace.routing.events.${event.reason}`)}</span>
                </div>
              ))}
              {!router.events(host).length && (
                <p className="text-small text-secondary">{t('workspace.routing.empty')}</p>
              )}
            </div>
          </DialogContent>
        </Dialog>
      )}
    </>
  )
}

function WorkspaceOpening({
  startup,
  busy,
  active,
}: {
  startup: WorkspaceStartup
  busy: boolean
  active: boolean
}) {
  const launching = useViewStore((s) => s.main.kind === 'launch')
  const failed = useProjectsStore((s) => s.error !== null)
  const pending = busy || (active && launching && !failed)
  useLayoutEffect(() => {
    if (pending) startup.show()
    else startup.hide()
    return startup.hide
  }, [startup, pending])
  return pending ? <WorkspaceRecovery startup={startup} /> : null
}

function WorkspaceRecovery({ startup }: { startup: WorkspaceStartup }) {
  const { t } = useTranslation('web')
  const { t: common } = useTranslation('common')
  const [slow, setSlow] = useState(false)
  useEffect(() => {
    const timer = window.setTimeout(() => setSlow(true), 8000)
    return () => window.clearTimeout(timer)
  }, [])
  useLayoutEffect(() => {
    startup.setLabel(slow ? t('connection.stillWaiting') : t('workspace.auth.loading'))
  }, [startup, slow, t])
  return slow
    ? createPortal(
        <div className="flex flex-wrap justify-center gap-2">
          <Button variant="outline" onClick={() => location.reload()}>
            {common('actions.retry')}
          </Button>
          <a className={buttonVariants({ variant: 'ghost' })} href="/?manage=1">
            {t('connection.chooseComputer')}
          </a>
        </div>,
        startup.actions,
      )
    : null
}
