import { useEffect, useRef, useState, type FormEvent } from 'react'
import ArrowRight02Icon from '@hugeicons/core-free-icons/ArrowRight02Icon'
import Mail01Icon from '@hugeicons/core-free-icons/Mail01Icon'
import SquareLock02Icon from '@hugeicons/core-free-icons/SquareLock02Icon'
import UserIcon from '@hugeicons/core-free-icons/UserIcon'
import ViewIcon from '@hugeicons/core-free-icons/ViewIcon'
import ViewOffIcon from '@hugeicons/core-free-icons/ViewOffIcon'
import { HugeiconsIcon } from '@hugeicons/react'
import { matchLocale } from '@shared/locale'
import en from '@shared/locales/en/web.json'
import zh from '@shared/locales/zh-CN/web.json'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { productName, productIcon } from '@renderer/lib/product'
import {
  requestEmailCode,
  validUsername,
  workspaceWrite,
  WorkspaceError,
  type AuthAction,
} from './api'
import { signIn, workspaceDestination, workspaceHome } from './access'

import { ProviderButtons } from './social'
import { words } from './identity'
const language = matchLocale(navigator.languages)
const phone = /iPhone|iPod|Android.*Mobile|Windows Phone/i.test(navigator.userAgent)
const { auth, errors, account } = (language === 'zh-CN' ? zh : en).workspace

type FormAction = AuthAction | 'reset'

type AuthProblem =
  | 'invalidInvite'
  | 'invalidUsername'
  | 'usernameTaken'
  | 'mismatch'
  | 'invalidReset'
  | 'invalidCode'
  | 'challenge'
  | 'invalidEmail'
  | 'sendFailed'
  | 'invalidLogin'
  | 'invalidRegistration'
  | 'emailUsed'
  | 'rateLimited'
  | 'request'

function authProblem(action: FormAction, error: unknown): AuthProblem {
  if (!(error instanceof WorkspaceError)) return 'request'
  if (error.code === 'invalid_invite') return 'invalidInvite'
  if (error.status === 429) return 'rateLimited'
  if (error.code === 'username_taken') return 'usernameTaken'
  if (error.code === 'invalid_username') return 'invalidUsername'
  if (action === 'login' && (error.status === 400 || error.status === 401)) return 'invalidLogin'
  if (action === 'reset' && error.status === 400) return 'invalidReset'
  if (action !== 'login' && error.status === 422) return 'invalidCode'
  if (action === 'register' && error.status === 409) return 'emailUsed'
  if (action === 'register' && error.status === 400) return 'invalidRegistration'
  return 'request'
}

function Ribbon() {
  return (
    <svg className="account-ribbon" viewBox="0 0 1600 1000" preserveAspectRatio="none" aria-hidden>
      {Array.from({ length: 84 }, (_, i) => {
        const t = i / 83
        return (
          <path
            key={i}
            d={`M -60 ${485 + 540 * t}
              C ${330 - 120 * t} ${-75 + 900 * t} ${330 + 90 * t} ${960 - 610 * t} 610 ${760 - 155 * t}
              S 935 ${180 + 505 * t} 1180 ${315 + 40 * t}
              S 1450 ${600 - 305 * t} 1660 ${220 - 370 * t}`}
          />
        )
      })}
    </svg>
  )
}

function SecurityCheck({ reset, onToken }: { reset: boolean; onToken: (token: string) => void }) {
  const frame = useRef<HTMLIFrameElement>(null)
  const [failed, setFailed] = useState(false)
  const [attempt, setAttempt] = useState(0)
  useEffect(() => {
    function receive(event: MessageEvent) {
      if (event.origin !== location.origin || event.source !== frame.current?.contentWindow) return
      if (event.data?.type === 'tutti-signup-ready') {
        clearTimeout(timer)
        setFailed(false)
        return
      }
      if (event.data?.type !== 'tutti-signup' || typeof event.data.token !== 'string') return
      clearTimeout(timer)
      onToken(event.data.token)
      setFailed(!event.data.token)
    }
    const timer = window.setTimeout(() => setFailed(true), 45000)
    window.addEventListener('message', receive)
    return () => {
      clearTimeout(timer)
      window.removeEventListener('message', receive)
    }
  }, [attempt, onToken])
  return (
    <>
      <iframe
        key={attempt}
        className="account-check"
        ref={frame}
        title={auth.security}
        src={reset ? '/api/workspace/reset-check' : '/api/workspace/signup-check'}
      />
      {failed && (
        <div className="flex items-center justify-between gap-2">
          <p role="alert">{errors.challenge}</p>
          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={() => {
              setFailed(false)
              onToken('')
              setAttempt(attempt + 1)
            }}
          >
            {auth.retry}
          </Button>
        </div>
      )}
    </>
  )
}

function AndroidDownload() {
  const [path, setPath] = useState('')
  useEffect(() => {
    const controller = new AbortController()
    void fetch('/workspace/android/latest.json', {
      signal: controller.signal,
      credentials: 'omit',
      redirect: 'error',
    })
      .then(async (response) => {
        if (!response.ok) return
        const { url } = (await response.json()) as { url?: unknown }
        if (typeof url !== 'string') return
        const link = URL.parse(url)
        if (
          link?.origin === location.origin &&
          /^\/workspace\/android\/Tutti-[0-9.]+\.apk$/.test(link.pathname)
        )
          setPath(link.pathname)
      })
      .catch(() => {})
    return () => controller.abort()
  }, [])
  return path ? (
    <a
      className="mt-3 block text-center text-xs text-muted-foreground hover:text-foreground hover:underline"
      download
      href={path}
    >
      {auth.android}
    </a>
  ) : null
}

function WorkspaceSignIn() {
  const destination = workspaceDestination()
  const afterLogin = destination ? '/' + destination : workspaceHome()
  const [identifier, setIdentifier] = useState('')
  const [username, setUsername] = useState('')
  const [visible, setVisible] = useState(false)
  const [expired, setExpired] = useState(
    () => new URLSearchParams(location.search).get('notice') === 'session-ended',
  )
  const [resetDone, setResetDone] = useState(false)
  const [action, setAction] = useState<FormAction>(
    location.pathname === '/forgot-password'
      ? 'reset'
      : location.pathname === '/register'
        ? 'register'
        : 'login',
  )
  const [pending, setPending] = useState(false)
  const [problem, setProblem] = useState<AuthProblem | null>(null)
  const resetting = action === 'reset'
  const login = action === 'login'
  const [token, setToken] = useState('')
  const [check, setCheck] = useState(0)
  const [invite, setInvite] = useState('')
  const [registration, setRegistration] = useState('open')
  const [challenge, setChallenge] = useState<{ email: string; id: string } | null>(() =>
    resetting && /^#reset=[a-zA-Z0-9_-]{43}$/.test(location.hash)
      ? { id: location.hash.slice(7), email: '' }
      : null,
  )
  useEffect(() => {
    if (location.hash.startsWith('#reset=')) history.replaceState(null, '', location.pathname)
    if (action !== 'register' || window.tutti?.workspaceRequest) return
    const ctrl = new AbortController()
    void fetch('/api/workspace/registration', { signal: ctrl.signal, cache: 'no-store' })
      .then((r) => r.json())
      .then((data: { registration: string }) => setRegistration(data.registration))
      .catch(() => {})
    return () => ctrl.abort()
  }, [action])
  const [retryAt, setRetryAt] = useState(0)
  const [remaining, setRemaining] = useState(0)
  const requesting = !login && !challenge
  const showCheck = requesting && !phone
  useEffect(() => {
    if (!retryAt) return
    const tick = () => {
      const seconds = Math.max(0, Math.ceil((retryAt - Date.now()) / 1000))
      setRemaining(seconds)
      if (!seconds) setRetryAt(0)
    }
    tick()
    const timer = window.setInterval(tick, 1000)
    return () => clearInterval(timer)
  }, [retryAt])
  const resetChallenge = () => {
    setChallenge(null)
    setToken('')
    setProblem(null)
    setVisible(false)
  }

  const switchPage = (next: FormAction) => {
    if (login && !identifier.includes('@')) setIdentifier('')
    setUsername('')
    resetChallenge()
    setRetryAt(0)
    setRemaining(0)
    setResetDone(false)
    setExpired(false)
    const path = next === 'reset' ? '/forgot-password' : '/' + next
    history.replaceState(null, '', destination ? path + '?next=' + destination : path)
    setAction(next)
  }

  const submit = async (event: FormEvent<HTMLFormElement>): Promise<void> => {
    event.preventDefault()
    if (pending || (showCheck && !token)) return
    const data = new FormData(event.currentTarget)
    const chosen = username.trim()
    if (action === 'register' && chosen && !validUsername(chosen)) {
      setProblem('invalidUsername')
      return
    }
    setPending(true)
    setProblem(null)
    try {
      const password = String(data.get('password') ?? '')
      if (login) {
        await signIn('login', { identifier: String(data.get('identifier') ?? '').trim(), password })
        location.replace(afterLogin)
        return
      }
      if (!challenge) {
        const email = String(data.get('email') ?? '').trim()
        const id = await requestEmailCode(
          {
            purpose: action,
            email,
            invite: invite.trim() || undefined,
            turnstile: phone ? null : token,
          },
          language,
        )
        setRetryAt(Date.now() + 60000)
        setChallenge({ email, id })
        setToken('')
        setPending(false)
        return
      }
      const credentials = {
        email: challenge.email || identifier.trim(),
        password,
        challengeId: challenge.id,
        code: String(data.get('code') ?? '').trim(),
      }
      if (resetting) {
        if (credentials.password !== data.get('confirmPassword')) {
          setProblem('mismatch')
          setPending(false)
          return
        }
        await workspaceWrite('/reset-password', 'POST', credentials)
        switchPage('login')
        setResetDone(true)
        setPending(false)
        return
      }
      await signIn('register', {
        ...credentials,
        invite: invite.trim() || undefined,
        username: chosen || undefined,
      })
      location.replace(afterLogin)
    } catch (error) {
      if (requesting) {
        setCheck((value) => value + 1)
        setToken('')
        const status = error instanceof WorkspaceError ? error.status : 0
        setProblem(
          status === 403
            ? 'challenge'
            : status === 400
              ? 'invalidEmail'
              : status === 429
                ? 'rateLimited'
                : 'sendFailed',
        )
      } else setProblem(authProblem(action, error))
      setPending(false)
    }
  }

  const title = resetting
    ? challenge
      ? auth.newPassword
      : auth.recover
    : challenge
      ? auth.verify
      : login
        ? auth.welcome
        : auth.create
  const caption =
    challenge && !challenge.email
      ? auth.resetHint
      : challenge
        ? (resetting ? auth.resetSent : auth.sent).replace('{{email}}', () => challenge.email)
        : resetting
          ? auth.resetHint
          : login
            ? auth.loginHint
            : auth.registerHint
  return (
    <>
      <h1>{title}</h1>
      {resetDone ? (
        <p role="status">{auth.resetDone}</p>
      ) : (
        <p className="account-caption wrap-anywhere">{caption}</p>
      )}
      <form onSubmit={(event) => void submit(event)}>
        <div hidden={!!challenge?.email}>
          <label htmlFor="workspace-email">{login ? auth.identifier : auth.email}</label>
          <div className="account-field">
            <HugeiconsIcon
              icon={login ? UserIcon : Mail01Icon}
              strokeWidth={1.9}
              size={18}
              aria-hidden
            />
            <Input
              id="workspace-email"
              name={login ? 'identifier' : 'email'}
              type={login ? 'text' : 'email'}
              value={identifier}
              onChange={(event) => setIdentifier(event.currentTarget.value)}
              autoComplete={login ? 'username' : 'email'}
              autoCapitalize="none"
              spellCheck={false}
              placeholder={login ? auth.identifierHint : 'name@example.com'}
              required
              disabled={pending || !!challenge?.email}
            />
          </div>
        </div>
        {action === 'register' && registration === 'invite' && (
          <>
            <label htmlFor="workspace-invite">{auth.invite}</label>
            <Input
              id="workspace-invite"
              required
              autoComplete="off"
              value={invite}
              onChange={(e) => setInvite(e.target.value)}
              disabled={pending || !!challenge}
            />
          </>
        )}
        {action === 'register' && registration === 'closed' && <p role="alert">{auth.closed}</p>}
        {action === 'register' && (
          <div>
            <label htmlFor="workspace-username">{auth.optionalUsername}</label>
            <div className="account-field">
              <HugeiconsIcon icon={UserIcon} strokeWidth={1.9} size={18} aria-hidden />
              <Input
                id="workspace-username"
                name="username"
                autoComplete="username"
                autoCapitalize="none"
                spellCheck={false}
                maxLength={24}
                value={username}
                onChange={(event) => {
                  setUsername(event.currentTarget.value)
                  if (problem === 'invalidUsername' || problem === 'usernameTaken') setProblem(null)
                }}
                placeholder={auth.usernameHint}
                disabled={pending}
              />
            </div>
          </div>
        )}
        {showCheck && <SecurityCheck key={check} reset={resetting} onToken={setToken} />}
        {challenge && (
          <div>
            <label htmlFor="workspace-code">{auth.code}</label>
            <div className="account-field">
              <HugeiconsIcon icon={Mail01Icon} strokeWidth={1.9} size={18} aria-hidden />
              <Input
                name="code"
                id="workspace-code"
                type="text"
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={6}
                pattern="[0-9]{6}"
                required
                disabled={pending}
                placeholder={auth.codeHint}
              />
            </div>
          </div>
        )}
        {!requesting && (
          <div>
            <div className="account-password-label">
              <label htmlFor="workspace-password">{resetting ? account.new : auth.password}</label>
              {login && (
                <Button
                  type="button"
                  variant="link"
                  disabled={pending}
                  onClick={() => switchPage('reset')}
                >
                  {auth.forgot}
                </Button>
              )}
            </div>
            <div className="account-field">
              <HugeiconsIcon icon={SquareLock02Icon} strokeWidth={1.9} size={18} aria-hidden />
              <Input
                key={action}
                id="workspace-password"
                name="password"
                type={visible ? 'text' : 'password'}
                autoComplete={login ? 'current-password' : 'new-password'}
                placeholder={login ? auth.enter : auth.minimum}
                minLength={login ? undefined : 8}
                required
                disabled={pending}
              />
              <Button
                variant="ghost"
                size="icon"
                type="button"
                aria-label={visible ? auth.hide : auth.show}
                disabled={pending}
                onClick={() => setVisible(!visible)}
              >
                <HugeiconsIcon
                  icon={visible ? ViewOffIcon : ViewIcon}
                  strokeWidth={1.9}
                  aria-hidden
                />
              </Button>
            </div>
          </div>
        )}
        {resetting && challenge && (
          <div>
            <label htmlFor="workspace-confirm">{auth.confirmPassword}</label>
            <div className="account-field">
              <HugeiconsIcon icon={SquareLock02Icon} strokeWidth={1.9} size={18} aria-hidden />
              <Input
                id="workspace-confirm"
                name="confirmPassword"
                type={visible ? 'text' : 'password'}
                autoComplete="new-password"
                required
                disabled={pending}
                placeholder={auth.repeatPassword}
                minLength={8}
              />
            </div>
            <p className="mt-2 text-sm text-muted-foreground">{auth.resetEffect}</p>
          </div>
        )}
        {challenge && (
          <div className="account-verify-actions">
            <Button type="button" variant="link" disabled={pending} onClick={resetChallenge}>
              {auth.editEmail}
            </Button>
            <Button
              type="button"
              variant="link"
              disabled={pending || remaining > 0}
              onClick={resetChallenge}
            >
              {remaining
                ? auth.countdown.replace('{{seconds}}', String(remaining))
                : auth.requestAgain}
            </Button>
          </div>
        )}
        {problem || (expired && login && !resetDone) ? (
          <p role="alert">{problem ? errors[problem] : errors.sessionEnded}</p>
        ) : null}
        <Button
          type="submit"
          className="account-submit"
          disabled={
            pending || (action === 'register' && registration === 'closed') || (showCheck && !token)
          }
        >
          {pending
            ? auth.pending
            : requesting
              ? auth.sendCode
              : resetting
                ? auth.reset
                : login
                  ? auth.login
                  : auth.register}
          {!pending && <HugeiconsIcon icon={ArrowRight02Icon} strokeWidth={1.9} aria-hidden />}
        </Button>
      </form>
      {!resetting && !challenge && (login || registration !== 'closed') && (
        <ProviderButtons disabled={pending} register={!login} invite={invite} />
      )}
      <div className="account-switch">
        {login ? auth.useRegister : resetting ? null : auth.useLogin}{' '}
        <Button
          variant="ghost"
          disabled={pending}
          onClick={() => switchPage(login ? 'register' : 'login')}
        >
          {login ? auth.register : resetting ? auth.backToLogin : auth.login}
        </Button>
      </div>
      {login && <AndroidDownload />}
      <div className="mt-3 flex items-center justify-center gap-4 text-xs text-muted-foreground">
        <a className="hover:text-foreground" href="/workspace/about.html">
          {words.about}
        </a>
        <a className="hover:text-foreground" href="/workspace/privacy.html">
          {words.privacy}
        </a>
      </div>
    </>
  )
}

export function AccountPage({ state }: { state: 'login' | 'error' }) {
  return (
    <main className="workspace-entry">
      <Ribbon />
      <section>
        <div className="account-brand">
          <img src={productIcon} alt="" width={44} height={44} />
          {productName}
        </div>
        {state === 'login' ? (
          <WorkspaceSignIn />
        ) : (
          <>
            <p role="alert">{errors.load}</p>
            <Button className="account-submit" onClick={() => location.reload()}>
              {auth.retry}
            </Button>
          </>
        )}
      </section>
    </main>
  )
}
