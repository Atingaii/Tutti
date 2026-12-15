import { hello, HostLink } from '@shared/remote/link'
import type { Hello } from '@shared/remote/protocol'
import { decodeRelayBytes } from '@shared/remote/relay'
import type { WorkspaceMachine } from './api'
import { workspaceDial } from './peers'
import type { WorkspaceSession } from './session'
import type { TerminalInfo } from '@shared/terminal-host'

// Only for an explicit click on a pre-control computer. Never take a command, user name,
// path or unit name from the account service. Existing installs use their own pinned key.
export function legacyUpdateCommand(origin: unknown, key: unknown): string {
  if (
    typeof origin !== 'string' ||
    !/^https:\/\/[a-z0-9.-]+(?::[0-9]{1,5})?$/.test(origin) ||
    URL.parse(origin)?.origin !== origin ||
    typeof key !== 'string' ||
    !/^[A-Za-z0-9+/]{59}=$/.test(key)
  )
    throw new Error('Invalid workspace update source')
  // Avoid running the install in the service it will restart. Let the short-lived shell
  // exit before the updater checks busy terminals. Never replace an existing trust pin.
  const script = [
    'set -eu',
    'umask 077',
    'if test -s "$HOME/.local/share/tutti/update-trust" || test -s "$HOME/.local/share/kettu-workspace/update-trust"; then exec systemctl --user start kettu-workspace-update.service; fi',
    'work=$(mktemp -d)',
    'trap "rm -rf -- \\"$work\\"" EXIT',
    'cd "$work"',
    `echo ${key} | openssl base64 -d > release.der`,
    `curl -qfsS --max-time 40 ${origin}/workspace/install.sh -o installer`,
    `curl -qfsS --max-time 40 ${origin}/workspace/install.sh.sig -o signature`,
    'openssl pkeyutl -verify -pubin -keyform DER -inkey release.der -rawin -in installer -sigfile signature',
    '/bin/sh installer --bootstrap-upgrade',
  ].join('; ')
  return `exec systemd-run --quiet --user --collect --on-active=5s --timer-property=AccuracySec=1s /bin/sh -c '${script}'`
}

export async function startLegacyUpdate(link: HostLink, origin: unknown, key: unknown) {
  return runUpdater(link, legacyUpdateCommand(origin, key))
}

export async function startConfirmedUpdate(link: HostLink, revision: number) {
  if (!Number.isSafeInteger(revision) || revision <= 0) throw new Error('Invalid revision')
  // The authenticated terminal only launches the installed updater. Its origin
  // and trust pin come from the enrolled computer, never from the browser.
  const command =
    'exec systemd-run --quiet --user --collect --on-active=5s --timer-property=AccuracySec=1s "$HOME/.local/share/tutti/current/node/bin/node" "$HOME/.local/share/tutti/current/daemon/workspace-update.cjs" --force-revision ' +
    String(revision)
  return runUpdater(link, command)
}
async function runUpdater(link: HostLink, command: string) {
  if (link.state.kind !== 'connected' || !link.state.welcome.terminal)
    throw new Error('Terminal access unavailable')
  const signal = AbortSignal.timeout(20_000)
  const request = (method: string, params?: unknown) => link.request(method, params, signal)
  // The terminal host only permits known folders. Never type into an existing terminal.
  const sessions = (await request('sessions.list', {})) as {
    projectPath: string
    scratch: boolean
  }[]
  const projectPath =
    sessions.find((s) => s.scratch)?.projectPath ??
    sessions[0]?.projectPath ??
    ((await request('projects.list')) as { path: string }[])[0]?.path
  if (!projectPath) throw new Error('No workspace terminal folder')
  const { id } = (await request('terminals.create', {
    projectPath,
    cols: 100,
    rows: 24,
  })) as TerminalInfo
  try {
    await request('terminals.input', { id, data: command + '\r' })
    for (;;) {
      await new Promise((resolve) => window.setTimeout(resolve, 400))
      const result = ((await request('terminals.list', { projectPath })) as TerminalInfo[]).find(
        (t) => t.id === id,
      )
      if (result?.exitCode === 0) return
      if (!result || result.exitCode !== null) throw new Error('Update service could not start')
    }
  } finally {
    await link.request('terminals.kill', { id }, AbortSignal.timeout(3000)).catch(() => {})
  }
}

/** The account screen can be open before the main workspace has been mounted. */
export async function withUpdateLink<T>(
  session: WorkspaceSession,
  client: Hello['client'],
  machine: WorkspaceMachine,
  account: string,
  run: (link: HostLink) => Promise<T>,
) {
  if (session.updateLink) {
    const existing = session.updateLink(machine)
    if (!existing) throw new Error('Computer identity changed')
    return run(existing)
  }
  const abort = new AbortController()
  const dial = workspaceDial(session, machine, abort.signal, () => false)
  const link = new HostLink({
    dial,
    routes: () => [{ key: 'host', relay: true, dial }],
    hostKey: decodeRelayBytes(machine.hostKey)!,
    key: await session.deviceKey(),
    hello: hello(client, undefined, account),
  })
  const timer = window.setTimeout(() => abort.abort(), 25_000)
  try {
    await new Promise<void>((resolve, reject) => {
      abort.signal.addEventListener('abort', () => reject(new Error('Computer unavailable')), {
        once: true,
      })
      link.onState((state) => {
        if (state.kind === 'connected') resolve()
        if (state.kind === 'stopped') reject(new Error('Computer unavailable'))
      })
      link.start()
    })
    return await run(link)
  } finally {
    window.clearTimeout(timer)
    abort.abort()
    link.stop()
  }
}
