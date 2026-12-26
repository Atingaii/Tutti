import './entry.css'
import { workspaceStartup } from './startup'
import { authorizeWorkspaceMarket } from '@renderer/lib/product'
import { matchLocale } from '@shared/locale'
import { isWorkspacePair } from '../browser-env'
import { installStaleChunkReload } from '../cache-refresh'
import { loadWorkspace, workspaceDestination, workspaceHome } from './access'

const language = matchLocale(navigator.languages)
document.documentElement.lang = language
installStaleChunkReload()

function loadingText(root: HTMLElement): string {
  if (language === 'zh-CN')
    return root.dataset.loadingZh || '\u6b63\u5728\u6253\u5f00\u5de5\u4f5c\u53f0\u2026'
  return root.dataset.loadingEn || 'Opening your workspace\u2026'
}

function activatePreloads(id: string): void {
  const hints = document.querySelector<HTMLTemplateElement>(`#${id}`)
  if (hints) document.head.append(hints.content)
}

async function enter(): Promise<void> {
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) location.reload()
  })
  const root = document.getElementById('root')!
  if (
    location.pathname === '/login' &&
    /^#(?:oauth|oauth-error|tutti-code|tutti-link)=/.test(location.hash)
  ) {
    const hash = location.hash
    history.replaceState(null, '', '/login')
    if (/^#tutti-code=[A-F0-9]{16}$/.test(hash)) {
      const { showReceipt } = await import('./account-page')
      showReceipt(root, hash.slice(12))
      return
    }
    const { completeWebSignIn, deliverLink } = await import('./identity')
    if (hash.startsWith('#tutti-link=')) return deliverLink(hash, root)
    await completeWebSignIn(hash)
  }

  const access = isWorkspacePair ? undefined : loadWorkspace()
  // On the workspace route, overlap the small link module with account lookup.
  // It starts no network checks or key registration until the snapshot is accepted.
  const network = location.pathname === '/' ? import('./prepare') : undefined
  void network?.catch(() => {})
  // Account chunks are modulepreloaded in <head>, so evaluate them only when signed out or on error.
  let accountPromise: Promise<typeof import('./account-page') | null> | null = null
  const loadAccount = () => (accountPromise ??= import('./account-page').catch(() => null))
  const startup = workspaceStartup(root, loadingText(root))
  let handedOff = false
  try {
    const snapshot = await access
    if (snapshot === null) {
      const expired = new URLSearchParams(location.search).get('notice') === 'session-ended'
      const destination = workspaceDestination()
      const route = ['/register', '/forgot-password'].includes(location.pathname)
        ? location.pathname
        : '/login'
      if (location.pathname !== '/forgot-password')
        history.replaceState(
          null,
          '',
          expired
            ? '/login?notice=session-ended'
            : destination
              ? `${route}?next=${destination}`
              : route,
        )
      const module = await loadAccount()
      if (!module) throw new Error('Account page unavailable')
      module.showAccount(root, 'login')
      return
    }
    const destination = workspaceDestination()
    if (snapshot && destination && location.pathname === '/login') {
      location.replace('/' + destination)
      return
    }
    authorizeWorkspaceMarket(snapshot?.admin === true)
    if (snapshot && location.pathname === '/market') {
      if (!snapshot.admin) {
        location.replace('/?manage')
        return
      }
      const { showMarket } = await import('./management-page')
      showMarket(root, snapshot)
      return
    }
    if (snapshot && location.pathname === '/admin') {
      if (!snapshot.admin) {
        location.replace('/?manage')
        return
      }
      const { showAdmin } = await import('./management-page')
      showAdmin(root, snapshot)
      return
    }
    if (
      snapshot &&
      location.pathname === '/forgot-password' &&
      (snapshot.needsPassword || location.hash.startsWith('#reset='))
    ) {
      const module = await loadAccount()
      if (!module) throw new Error('Account page unavailable')
      module.showAccount(root, 'login')
      return
    }
    if (snapshot && location.pathname !== '/') history.replaceState(null, '', workspaceHome())
    const ready = import('./locale-resources').then(({ localeReady }) => localeReady)
    if (snapshot) {
      activatePreloads('workspace-preloads')
      // Start the authenticated device and presence checks during the renderer download.
      const [prepared, { startWorkspace }] = await Promise.all([
        (network ?? import('./prepare')).then(({ prepareWorkspace }) =>
          prepareWorkspace(snapshot, ready, () => activatePreloads('workspace-app-preloads')),
        ),
        ready.then(() => import('./start')),
      ])
      await startWorkspace(snapshot, prepared, startup)
      handedOff = true
    } else {
      await ready
      const { start } = await import('../main')
      await start()
    }
  } catch {
    const module = await loadAccount()
    if (module) {
      module.showAccount(root, 'error')
    } else {
      // Keep a reload action even if the account UI chunk itself failed.
      const retry = document.createElement('button')
      retry.textContent = '↻ ' + document.title
      retry.onclick = () => location.reload()
      root.replaceChildren(retry)
    }
  } finally {
    if (!handedOff) startup.hide()
  }
}

void enter()
