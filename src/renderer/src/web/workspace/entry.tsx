import './entry.css'
import { matchLocale } from '@shared/locale'
import en from '@shared/locales/en/web.json'
import zh from '@shared/locales/zh-CN/web.json'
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
  const access = isWorkspacePair ? undefined : loadWorkspace()
  const account = import('./account-page').catch(() => null)
  // Show the existing status even if the React chunks are still in flight on a cold visit.
  const delayed = window.setTimeout(() => {
    const main = document.createElement('main')
    main.className = 'workspace-entry'
    const message = document.createElement('p')
    message.setAttribute('role', 'status')
    message.textContent = (language === 'zh-CN' ? zh : en).workspace.auth.loading
    main.append(message)
    root.replaceChildren(main)
  }, 180)
  try {
    const snapshot = await access
    if (snapshot === null) {
      const expired = new URLSearchParams(location.search).get('notice') === 'session-ended'
      const route = ['/register', '/forgot-password'].includes(location.pathname)
        ? location.pathname
        : '/login'
      history.replaceState(null, '', expired ? '/login?notice=session-ended' : route)
      const module = await account
      if (!module) throw new Error('Account page unavailable')
      module.showAccount(root, 'login')
      return
    }
    if (snapshot && location.pathname !== '/') history.replaceState(null, '', workspaceHome())
    const ready = import('./locale-resources').then(({ localeReady }) => localeReady)
    if (snapshot) {
      const hints = document.querySelector<HTMLTemplateElement>('#workspace-preloads')
      if (hints) document.head.append(hints.content)
      // Start the authenticated device and presence checks during the renderer download.
      const [prepared, { startWorkspace }] = await Promise.all([
        import('./prepare').then(({ prepareWorkspace }) => prepareWorkspace(snapshot, ready)),
        ready.then(() => import('./start')),
      ])
      clearTimeout(delayed)
      await startWorkspace(snapshot, prepared)
    } else {
      await ready
      const { start } = await import('../main')
      clearTimeout(delayed)
      await start()
    }
  } catch {
    clearTimeout(delayed)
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
    clearTimeout(delayed)
  }
}

void enter()
