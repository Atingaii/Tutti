import { useEffect, useState } from 'react'
import { matchLocale } from '@shared/locale'
import en from '@shared/locales/en/identity.json'
import zh from '@shared/locales/zh-CN/identity.json'
import { workspaceWrite, WorkspaceError, type SocialProvider } from './api'
import { completeLogin, workspaceDestination } from './access'

export const words = matchLocale(navigator.languages) === 'zh-CN' ? zh : en
const proofKey = 'tutti.signin.request'
const failureKey = 'tutti.signin.error'
const encode = (raw: Uint8Array) =>
  btoa(String.fromCharCode(...raw))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '')
export function problem(error: unknown) {
  const code = error instanceof WorkspaceError ? error.code : undefined
  return code && Object.hasOwn(words, code) ? words[code as keyof typeof words] : words.oauth_failed
}
export async function begin(
  provider: SocialProvider,
  action: 'register' | 'login' | 'link',
  invite?: string,
  sessionId?: string,
  password?: string,
  signal?: AbortSignal,
) {
  const popup =
    action === 'link' && typeof BroadcastChannel !== 'undefined'
      ? window.open('about:blank', '_blank', 'popup,width=540,height=720')
      : null
  if (popup) {
    popup.opener = null
    popup.document.title = words.wait
    popup.document.body.textContent = words.wait
  }
  try {
    const verifier = encode(crypto.getRandomValues(new Uint8Array(32)))
    const challenge = encode(
      new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))),
    )
    const response = await workspaceWrite(
      '/oauth/start',
      'POST',
      { provider, action, challenge, invite, password, client: 'web', popup: !!popup },
      sessionId,
    )
    const data = await response.json()
    const target = new URL(data.url)
    signal?.throwIfAborted()

    if (
      target.origin + target.pathname !==
        (provider === 'google'
          ? 'https://accounts.google.com/o/oauth2/v2/auth'
          : 'https://github.com/login/oauth/authorize') ||
      target.searchParams.get('code_challenge') !== challenge
    )
      throw Error('Invalid authorization endpoint')
    if (popup) {
      const state = data.state
      if (
        typeof state !== 'string' ||
        !/^[\w-]{43}$/.test(state) ||
        target.searchParams.get('state') !== state
      )
        throw Error('Invalid state')
      const ticket = await waitForLink(popup, target, state, signal)
      await workspaceWrite('/oauth/finish', 'POST', { ticket, verifier }, sessionId)
      return true
    }
    sessionStorage.setItem(
      proofKey,
      JSON.stringify({ verifier, action, sessionId, admin: workspaceDestination() === 'admin' }),
    )
    location.assign(target.href)
    return false
  } finally {
    if (popup && !popup.closed) popup.close()
  }
}

// COOP can sever window.opener during the provider redirect. Only the original
// tab knows the verifier, and only its authenticated session can redeem the ticket.
function waitForLink(popup: Window, target: URL, state: string, signal?: AbortSignal) {
  return new Promise<string>((resolve, reject) => {
    const channel = new BroadcastChannel('tutti.link.' + state)
    const timer = setTimeout(() => finish(), 300000)
    const cancel = () => finish('cancelled')
    function finish(ticket?: string) {
      clearTimeout(timer)
      channel.close()
      signal?.removeEventListener('abort', cancel)
      if (ticket && /^[\w-]{43}$/.test(ticket)) resolve(ticket)
      else
        reject(
          new WorkspaceError(400, ticket === 'cancelled' ? 'oauth_cancelled' : 'oauth_expired'),
        )
    }
    signal?.addEventListener('abort', cancel, { once: true })
    channel.onmessage = ({ data }) => {
      if (typeof data !== 'string') return
      channel.postMessage('received')
      finish(data)
    }
    try {
      popup.location.replace(target.href)
    } catch {
      cancel()
    }
  })
}

export function deliverLink(hash: string, root: HTMLElement) {
  const parts = /^#tutti-link=([\w-]{43})=([\w-]{43}|cancelled)$/.exec(hash)
  if (!parts || typeof BroadcastChannel === 'undefined') {
    root.textContent = words.oauth_expired
    return
  }
  const channel = new BroadcastChannel('tutti.link.' + parts[1])
  root.textContent = words.wait
  const timer = setTimeout(() => {
    channel.close()
    root.textContent = words.oauth_expired
  }, 6000)
  channel.onmessage = ({ data }) => {
    if (data !== 'received') return
    clearTimeout(timer)
    channel.close()
    root.textContent = words.returnWindow
    window.close()
  }
  channel.postMessage(parts[2])
}

export async function completeWebSignIn(fragment: string) {
  const data = sessionStorage.getItem(proofKey)
  sessionStorage.removeItem(proofKey)
  const saved = data ? JSON.parse(data) : null
  const link = saved?.action === 'link'
  try {
    if (!fragment.startsWith('#oauth=')) throw new WorkspaceError(400, 'oauth_cancelled')
    if (!saved) throw new WorkspaceError(400, 'oauth_expired')
    const submit = () =>
      workspaceWrite(
        '/oauth/finish',
        'POST',
        { ticket: fragment.slice(7), verifier: saved.verifier },
        saved.sessionId,
      )
    if (link) await submit()
    else await completeLogin(submit)
    history.replaceState(null, '', link ? '/?manage' : saved.admin ? '/admin' : '/')
  } catch (error) {
    sessionStorage.setItem(failureKey, problem(error))
    history.replaceState(
      null,
      '',
      link ? '/?manage' : saved?.action === 'register' ? '/register' : '/login',
    )
  }
}
export function useFeedback() {
  const [message, setMessage] = useState(() => sessionStorage.getItem(failureKey) ?? '')
  useEffect(() => {
    sessionStorage.removeItem(failureKey)
  }, [])
  return [message, setMessage] as const
}
