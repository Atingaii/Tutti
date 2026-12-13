import { createRoot } from 'react-dom/client'
import { AccountPage } from './sign-in'

export function showAccount(root: HTMLElement, state: 'login' | 'error') {
  createRoot(root).render(<AccountPage state={state} />)
}
