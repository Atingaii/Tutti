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
) {
  const verifier = encode(crypto.getRandomValues(new Uint8Array(32)))
  const challenge = encode(
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))),
  )
  const response = await workspaceWrite(
    '/oauth/start',
    'POST',
    { provider, action, challenge, invite, password, client: 'web' },
    sessionId,
  )
  const target = new URL((await response.json()).url)
  if (
    target.origin + target.pathname !==
      (provider === 'google'
        ? 'https://accounts.google.com/o/oauth2/v2/auth'
        : 'https://github.com/login/oauth/authorize') ||
    target.searchParams.get('code_challenge') !== challenge
  )
    throw Error('Invalid authorization endpoint')
  sessionStorage.setItem(
    proofKey,
    JSON.stringify({ verifier, action, sessionId, admin: workspaceDestination() === 'admin' }),
  )
  location.assign(target.href)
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
    location.replace(link ? '/?manage' : saved.admin ? '/admin' : '/')
  } catch (error) {
    sessionStorage.setItem(failureKey, problem(error))
    location.replace(link ? '/?manage' : saved?.action === 'register' ? '/register' : '/login')
  }
}
export function useFeedback() {
  const [message, setMessage] = useState(() => sessionStorage.getItem(failureKey) ?? '')
  useEffect(() => {
    sessionStorage.removeItem(failureKey)
  }, [])
  return [message, setMessage] as const
}
