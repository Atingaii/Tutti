import { webBase } from '../base'
import type { WorkspacePreparation } from './prepare'
import '../web.css'
import { createRoot } from 'react-dom/client'
import { deviceId } from '@shared/remote/device'
import type { HostLink } from '@shared/remote/link'
import { decodeRelayBytes } from '@shared/remote/relay'
import { writeJson } from '@renderer/lib/storage'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { initSettings } from '@renderer/stores/settings'
import { deviceName } from '../device-name'
import type { RelayPageBase } from '../relay/start'
import type { WorkspaceMachine, WorkspaceSnapshot } from './api'
import { workspaceLinks, workspacePeers } from './peers'
import type { WorkspaceStartup } from './startup'
import { WorkspaceWorkbench } from './workbench'
import {
  type WorkspaceNotice,
  computerPage,
  expiredSession,
  workspaceHome,
  type WorkspaceSession,
} from './session'

export async function startWorkspace(
  snapshot: WorkspaceSnapshot,
  prepared: WorkspacePreparation,
  startup: WorkspaceStartup,
): Promise<void> {
  const { session } = prepared
  const base = webBase
  document.documentElement.dataset.platform = window.tutti.platform
  document.documentElement.dataset.client = window.tutti.client
  await initSettings()
  const params = new URLSearchParams(location.search)
  useWorkspaceStore.setState({ email: snapshot.account.email, settingsOpen: params.has('manage') })
  if (params.has('manage') || params.has('notice')) history.replaceState(null, '', workspaceHome())
  const preferredKey = 'kettu.workspace.computer.' + snapshot.account.id
  createRoot(base.root).render(
    <WorkspaceWorkbench
      initial={snapshot}
      startup={startup}
      session={session}
      prepared={prepared}
      target={params.get('computer')}
      preferredKey={preferredKey}
      unavailable={params.get('notice') === 'computer-unavailable'}
      connect={async (root, current, machine) => {
        await openMachine({ ...base, root }, current, session, machine, () => {
          writeJson(preferredKey, machine.id)
          // Once the explicit switch succeeds a reload may use any online computer.
          if (params.has('computer')) history.replaceState(null, '', workspaceHome())
        })
      }}
    />,
  )
}

async function openMachine(
  base: RelayPageBase,
  snapshot: WorkspaceSnapshot,
  session: WorkspaceSession,
  machine: WorkspaceMachine,
  connected: () => void,
): Promise<void> {
  const abort = new AbortController()
  const { signal } = abort
  let linked: HostLink | null = null
  let welcomed = false
  let leaving = false
  let stopWatching: (() => void) | undefined
  let registered = snapshot.machines
  const close = (): void => {
    abort.abort()
    stopWatching?.()
    linked?.stop()
  }
  const leave = (notice?: WorkspaceNotice): void => {
    if (leaving) return
    leaving = true
    close()
    if (notice === 'session-ended') {
      session.returnToLogin()
    } else {
      location.replace(workspaceHome(notice))
    }
  }
  try {
    // All workspace connections need virtual frames. Fetch the module during
    // key lookup so launchApp does not add a separate network round trip.
    const [{ launchApp }, key] = await Promise.all([
      import('../launch'),
      session.deviceKey(),
      import('../virtual-frames'),
    ])
    const [browser, primary] = await Promise.all([
      deviceId(key.publicKey),
      deviceId(decodeRelayBytes(machine.hostKey)!),
    ])
    useWorkspaceStore.setState({ historyScope: { browser, primary } })
    const peers = workspacePeers(machine, session, key, base.client, snapshot.account.id, signal)
    await peers.reconcile(snapshot)
    const routing = workspaceLinks(session, machine, signal)
    await launchApp(
      {
        ...routing.options,
        peerLink: peers.peerLink,
        key,
        hostKey: decodeRelayBytes(machine.hostKey)!,
        known: { name: machine.name, deviceName: deviceName(base.browser) },
        relayId: machine.relayId,
        others: {
          has: (id) => id !== machine.relayId && registered.some(({ relayId }) => relayId === id),
          open: (relayId) => {
            const other = registered.find((entry) => entry.relayId === relayId)
            if (other) location.assign(computerPage(other.id))
          },
        },
        paired: null,
        client: base.client,
        account: snapshot.account.id,
        settings: base.settings,
        address: null,
        storage: null,
        forget: async () => leave(),
        removed: () => leave('computer-unavailable'),
        remember: () => {},
        virtualFrames: true,
        overrides: (link, api) => {
          linked = link
          routing.attach(link)
          link.onState((state) => {
            if (state.kind === 'connected' && !welcomed) {
              welcomed = true
              connected()
            }
            if (state.kind === 'stopped' && state.reason === 'other_account') {
              leave('computer-unavailable')
            }
          })
          stopWatching = session.watch(
            async () => {
              try {
                const next = await session.poll()
                if (signal.aborted) return
                registered = next.machines
                const current = registered.find(({ id }) => id === machine.id)
                if (
                  current?.relayId !== machine.relayId ||
                  current.hostKey !== machine.hostKey ||
                  current.deviceKey !== machine.deviceKey
                )
                  return leave('computer-unavailable')
                await peers.reconcile(next)
              } catch (error) {
                if (!signal.aborted && expiredSession(error)) leave('session-ended')
              }
            },
            { immediate: false },
          )
          return { hosts: peers.api(api.hosts, link) }
        },
      },
      base.root,
    )
  } catch (error) {
    close()
    throw error
  }
  window.addEventListener('pagehide', close, { once: true })
}
