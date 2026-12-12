import './entry.css'
import { createRoot } from 'react-dom/client'
import { matchLocale } from '@shared/locale'
import { isWorkspacePair } from '../browser-env'
import { AccountPage } from './sign-in'
import { loadWorkspace, workspaceHome } from './session'

const language = matchLocale(navigator.languages)
document.documentElement.lang = language

async function enter(): Promise<void> {
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) location.reload()
  })
  const root = document.getElementById('root')!
  const page = createRoot(root)
  const delayed = window.setTimeout(() => page.render(<AccountPage state="loading" />), 400)
  try {
    const snapshot = isWorkspacePair ? undefined : await loadWorkspace()
    if (snapshot === null) {
      const expired = new URLSearchParams(location.search).get('notice') === 'session-ended'
      const route = ['/register', '/forgot-password'].includes(location.pathname)
        ? location.pathname
        : '/login'
      history.replaceState(null, '', expired ? '/login?notice=session-ended' : route)
      page.render(<AccountPage state="login" />)
      return
    }
    if (snapshot && location.pathname !== '/') history.replaceState(null, '', workspaceHome())
    const { start } = await import('../main')
    clearTimeout(delayed)
    page.unmount()
    await start(snapshot)
  } catch {
    clearTimeout(delayed)
    page.unmount()
    createRoot(root).render(<AccountPage state="error" />)
  } finally {
    clearTimeout(delayed)
  }
}

void enter()
