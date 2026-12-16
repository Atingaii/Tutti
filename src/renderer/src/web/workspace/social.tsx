import { useEffect, useState } from 'react'
import { HugeiconsIcon } from '@hugeicons/react'
import { GithubIcon } from '@hugeicons/core-free-icons/dist/esm/index'
import google from '@lobehub/icons-static-svg/icons/google-color.svg?url'
import { Button } from '@renderer/components/ui/button'
import { workspaceWrite, type SocialProvider } from './api'
import { completeLogin } from './access'
import { begin, problem, useFeedback, words } from './identity'

const both: SocialProvider[] = ['github', 'google']

export function Mark({ provider }: { provider: SocialProvider }) {
  return provider === 'google' ? (
    <img src={google} className="size-4" alt="" />
  ) : (
    <HugeiconsIcon icon={GithubIcon} size={17} strokeWidth={1.9} aria-hidden />
  )
}

export function ProviderButtons({
  disabled,
  register = false,
  invite,
  connected,
}: {
  disabled: boolean
  register?: boolean
  invite?: string
  connected?: () => Promise<void>
}) {
  const [available, setAvailable] = useState<SocialProvider[]>(connected ? both : [])
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useFeedback()
  useEffect(() => {
    if (connected) return
    const ctl = new AbortController()
    void fetch('/api/workspace/oauth/providers', {
      redirect: 'error',
      cache: 'no-store',
      signal: ctl.signal,
    })
      .then(async (r) => {
        if (!r.ok) return
        const result = await r.json()
        if (Array.isArray(result.providers))
          setAvailable(both.filter((p) => result.providers.includes(p)))
      })
      .catch(() => {})
    return () => ctl.abort()
  }, [connected])
  const start = async (p: SocialProvider) => {
    setBusy(true)
    setMessage('')
    try {
      if (connected) {
        const result = await workspaceWrite('/oauth/connect', 'POST', { provider: p })
        if (result.ok) {
          await completeLogin(() => Promise.resolve(result))
          await connected()
        }
      } else await begin(p, register ? 'register' : 'login', invite?.trim())
    } catch (e) {
      setMessage(problem(e))
    } finally {
      setBusy(false)
    }
  }
  if (!available.length && !message) return null
  return (
    <div className="mt-3 grid gap-2">
      <div className="flex items-center gap-3 text-xs text-muted-foreground">
        <span className="h-px flex-1 bg-border" />
        {busy && connected ? words.wait : words.or}
        <span className="h-px flex-1 bg-border" />
      </div>
      <div className="grid grid-flow-col auto-cols-fr gap-2.5">
        {available.map((p) => (
          <Button
            key={p}
            type="button"
            variant="outline"
            disabled={busy || disabled}
            onClick={() => void start(p)}
          >
            <Mark provider={p} />
            {words[p]}
          </Button>
        ))}
      </div>
      {message && (
        <div role="alert" className="text-sm text-destructive">
          {message}
        </div>
      )}
    </div>
  )
}

export function Receipt({ code }: { code: string }) {
  const [copied, setCopied] = useState(false)
  return (
    <main className="workspace-entry">
      <section>
        <h1>{words.returnTitle}</h1>
        <p className="account-caption">{words.returnHint}</p>
        <code className="my-5 block select-all text-center font-mono text-lg tracking-widest">
          {code}
        </code>
        <Button
          className="w-full"
          onClick={() =>
            void navigator.clipboard
              .writeText(code)
              .then(() => setCopied(true))
              .catch(() => setCopied(false))
          }
        >
          {copied ? words.copied : words.copy}
        </Button>
      </section>
    </main>
  )
}
