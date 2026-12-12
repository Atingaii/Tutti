import './entry.css'
import { matchLocale } from '@shared/locale'
import { isWorkspacePair } from '../browser-env'
import { installStaleChunkReload } from '../cache-refresh'
import { loadWorkspace, workspaceHome } from './access'

const language = matchLocale(navigator.languages)
document.documentElement.lang = language
installStaleChunkReload()

async function enter(): Promise<void> {
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) location.reload()
  })
  const root = document.getElementById('root')!
  // Fetch account controls alongside the session lookup. An authenticated visit
  // can start loading the bridge without waiting for React to evaluate.
  const account = import('./account-page').catch(() => null)
  let page: ReturnType<typeof import('./account-page').showAccount> | undefined
  let waiting = true
  const delayed = window.setTimeout(() => {
    void account.then((module) => {
      if (waiting && module) page = module.showAccount(root, 'loading')
    })
  }, 400)
  try {
    const snapshot = isWorkspacePair ? undefined : await loadWorkspace()
    if (snapshot === null) {
      const expired = new URLSearchParams(location.search).get('notice') === 'session-ended'
      const route = ['/register', '/forgot-password'].includes(location.pathname)
        ? location.pathname
        : '/login'
      history.replaceState(null, '', expired ? '/login?notice=session-ended' : route)
      const module = await account
      if (!module) throw new Error('Account page unavailable')
      page?.unmount()
      module.showAccount(root, 'login')
      return
    }
    if (snapshot && location.pathname !== '/') history.replaceState(null, '', workspaceHome())
    // Renderer modules read the bridge at evaluation time, including the locale.
    if (snapshot) {
      const { webBase } = await import('../base')
      const { startWorkspace } = await import('./start')
      waiting = false
      page?.unmount()
      await startWorkspace(webBase, snapshot)
    } else {
      const { start } = await import('../main')
      waiting = false
      page?.unmount()
      await start()
    }
  } catch {
    waiting = false
    page?.unmount()
    const module = await account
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
    waiting = false
    clearTimeout(delayed)
  }
}

void enter()
