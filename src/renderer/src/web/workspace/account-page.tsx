import { createRoot } from 'react-dom/client'
import { AccountPage } from './sign-in'

export function showAccount(root: HTMLElement, state: 'loading' | 'login' | 'error') {
  const page = createRoot(root)
  page.render(<AccountPage state={state} />)
  return page
}
