import { createRoot } from 'react-dom/client'
import { Receipt } from './social'
import { AccountPage } from './sign-in'

export function showAccount(root: HTMLElement, state: 'login' | 'error') {
  createRoot(root).render(<AccountPage state={state} />)
}

export function showReceipt(root: HTMLElement, code: string) {
  createRoot(root).render(<Receipt code={code} />)
}
