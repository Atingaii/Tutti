import { useEffect, useRef, useState } from 'react'
import { TUTTI_ORIGIN } from '@shared/remote/workspace'
import { Button, buttonVariants } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import {
  Dialog,
  DialogContent,
  DialogTitle,
  DialogDescription,
  DialogFooter,
  DialogHeader,
} from '@renderer/components/ui/dialog'
import { workspaceWrite, WorkspaceError, type WorkspaceSnapshot, type SocialProvider } from './api'
import { Mark } from './social'
import { begin, problem, useFeedback, words } from './identity'

import { providerPhoto, thumbnail } from './avatar'

export function AccountAvatar({ account }: { account: WorkspaceSnapshot['account'] }) {
  return (
    <span
      aria-hidden
      className="grid size-11 shrink-0 place-items-center overflow-hidden rounded-full bg-subtle text-ui font-semibold text-secondary"
    >
      {account.avatarUrl ? (
        <img className="size-full object-cover" src={account.avatarUrl} alt="" />
      ) : (
        Array.from((account.name || account.username || account.email).trim())
          .slice(0, 2)
          .join('')
          .toUpperCase()
      )}
    </span>
  )
}

export function ProfileControls({
  snapshot,
  refresh,
}: {
  snapshot: WorkspaceSnapshot
  refresh: () => Promise<void>
}) {
  const { account, sessionId, identities, providers } = snapshot
  const desktop = !!window.tutti?.workspaceRequest
  const [editing, setEditing] = useState<SocialProvider | 'profile' | null>(null)
  const [avatar, setAvatar] = useState(account.avatarUrl)
  const [selection, select] = useState<{
    source: NonNullable<WorkspaceSnapshot['avatarOrigin']>
    key?: string
  }>()
  const authorization = useRef<AbortController | null>(null)
  const [waiting, setWaiting] = useState(false)
  useEffect(() => () => authorization.current?.abort(), [])

  const [name, setName] = useState(account.name ?? '')
  const [busy, setBusy] = useState(false)
  const [error, report] = useState('')
  const input = useRef<HTMLInputElement>(null)
  const [message, setMessage] = useFeedback()
  const bound = identities?.find((item) => item.provider === editing)
  function show(key: SocialProvider | 'profile') {
    setName(account.name ?? '')
    setAvatar(account.avatarUrl)
    select(undefined)
    report('')
    setMessage('')
    setEditing(key)
  }
  const upload = async (file: File) => {
    setBusy(true)
    report('')
    try {
      setAvatar(await thumbnail(file))
      select({ source: 'custom' })
    } catch (e) {
      report(e instanceof Error && e.message === words.format ? words.format : words.imageError)
    } finally {
      setBusy(false)
    }
  }
  const choose = async (source: SocialProvider | 'custom', key?: string) => {
    setBusy(true)
    report('')
    try {
      setAvatar(await providerPhoto(sessionId, source, key))
      select({ source, key })
    } catch {
      report(words.photo_unavailable)
    } finally {
      setBusy(false)
    }
  }
  const selected = selection?.source ?? snapshot.avatarOrigin
  const submit = async (password: string) => {
    if (!editing || busy) return
    setBusy(true)
    report('')
    try {
      if (editing === 'profile') {
        await workspaceWrite(
          '/profile',
          'POST',
          {
            name: name.trim(),
            avatarUrl: avatar ?? null,
            ...(!desktop &&
              (selection
                ? { avatarOrigin: selection.source, pictureKey: selection.key }
                : { nameOnly: true })),
          },
          sessionId,
        )
        setMessage(words.saved)
      } else if (bound) {
        await workspaceWrite('/oauth/unlink', 'POST', { provider: editing, password }, sessionId)
      } else {
        const controller = new AbortController()
        authorization.current = controller
        setWaiting(true)
        if (!(await begin(editing, 'link', undefined, sessionId, password, controller.signal)))
          return
        setMessage(words.linked)
      }
      await refresh()
      setEditing(null)
    } catch (e) {
      if (!authorization.current?.signal.aborted)
        report(e instanceof WorkspaceError ? problem(e) : words.saveError)
    } finally {
      authorization.current = null
      setWaiting(false)
      setBusy(false)
    }
  }
  return (
    <div className="border-t border-border px-4 py-2">
      <div className="flex flex-wrap items-center justify-between gap-2 py-1">
        <span className="text-meta font-medium">{words.profile}</span>
        <Button size="sm" variant="outline" onClick={() => show('profile')}>
          {words.edit}
        </Button>
      </div>
      {message && (
        <p className="my-1 text-small text-secondary" role="status">
          {message}
        </p>
      )}
      {providers?.length ? (
        <div className="mt-2 border-t border-border py-2">
          <h3 className="mb-1 text-meta font-medium">{words.access}</h3>
          {providers.map((provider) => {
            const link = identities?.find((item) => item.provider === provider)
            return (
              <div key={provider} className="flex items-center gap-3 py-2">
                <Mark provider={provider} />
                <div className="min-w-0 flex-1 text-meta">
                  <p>{words[provider]}</p>
                  <p className="truncate text-small text-secondary">
                    {link ? link.email || words.linked : words.unlinked}
                  </p>
                </div>
                {!desktop && !snapshot.needsPassword && (
                  <Button variant="outline" size="sm" onClick={() => show(provider)}>
                    {link ? words.unlink : words.link}
                  </Button>
                )}
              </div>
            )
          })}
          {snapshot.needsPassword && (
            <div className="mt-1 flex flex-wrap items-center justify-between gap-2 text-small text-secondary">
              <span>{words.recovery}</span>
              <a
                className={buttonVariants({ variant: 'outline', size: 'sm' })}
                target={desktop ? '_blank' : undefined}
                rel="noreferrer"
                href={TUTTI_ORIGIN + '/forgot-password'}
              >
                {words.setPassword}
              </a>
            </div>
          )}
          {desktop && (
            <a
              className="text-small text-link hover:underline"
              target="_blank"
              rel="noreferrer"
              href={TUTTI_ORIGIN + '/?manage'}
            >
              {words.manage}
            </a>
          )}
        </div>
      ) : null}
      <Dialog
        open={!!editing}
        onOpenChange={(open) => {
          if (!open && (!busy || waiting)) {
            authorization.current?.abort()
            setEditing(null)
          }
        }}
      >
        <DialogContent className="sm:max-w-sm">
          <form
            className="grid gap-4"
            onSubmit={(event) => {
              event.preventDefault()
              void submit(String(new FormData(event.currentTarget).get('password') ?? ''))
            }}
          >
            <DialogHeader>
              <DialogTitle>
                {!editing || editing === 'profile'
                  ? words.edit
                  : (bound ? words.unlink : words.link) + ' ' + words[editing]}
              </DialogTitle>
              <DialogDescription>
                {editing === 'profile'
                  ? words.format
                  : bound
                    ? words.confirmRemove
                    : words.confirmLink}
              </DialogDescription>
            </DialogHeader>
            {editing === 'profile' ? (
              <>
                <div className="flex flex-wrap items-center gap-2">
                  <AccountAvatar account={{ ...account, name, avatarUrl: avatar }} />
                  <input
                    type="file"
                    className="hidden"
                    ref={input}
                    accept="image/jpeg,image/png,image/webp"
                    onChange={(event) => {
                      const file = event.target.files?.[0]
                      event.target.value = ''
                      if (file) void upload(file)
                    }}
                  />
                  <Button
                    variant="outline"
                    type="button"
                    size="sm"
                    disabled={busy}
                    onClick={() => input.current?.click()}
                  >
                    {avatar ? words.upload : words.photo}
                  </Button>
                  {avatar && (
                    <Button
                      variant="ghost"
                      type="button"
                      size="sm"
                      disabled={busy}
                      onClick={() => {
                        setAvatar(undefined)
                        select({ source: 'none' })
                      }}
                    >
                      {words.remove}
                    </Button>
                  )}
                </div>
                {!desktop && !!identities?.length && (
                  <div className="grid gap-2">
                    <span className="text-meta font-medium">{words.source}</span>
                    <div className="flex flex-wrap gap-2">
                      {snapshot.hasCustomAvatar && (
                        <Button
                          variant={selected === 'custom' ? 'secondary' : 'outline'}
                          type="button"
                          size="sm"
                          aria-pressed={selected === 'custom'}
                          disabled={busy}
                          onClick={() => void choose('custom')}
                        >
                          {words.custom}
                        </Button>
                      )}
                      {identities.map(({ provider, pictureKey }) => (
                        <Button
                          key={provider}
                          type="button"
                          size="sm"
                          variant={selected === provider ? 'secondary' : 'outline'}
                          aria-pressed={selected === provider}
                          disabled={busy || !pictureKey}
                          onClick={() => void choose(provider, pictureKey)}
                        >
                          <Mark provider={provider} />
                          {words[provider]}
                        </Button>
                      ))}
                    </div>
                    {identities.some((i) => i.provider === 'google' && !i.pictureKey) && (
                      <p className="text-small text-secondary">{words.googlePhoto}</p>
                    )}
                  </div>
                )}
                <label className="grid gap-2 text-meta">
                  {words.name}
                  <Input
                    value={name}
                    maxLength={48}
                    onChange={(e) => setName(e.target.value)}
                    placeholder={words.defaultName}
                  />
                </label>
              </>
            ) : (
              <label className="grid gap-2 text-meta">
                {words.password}
                <Input required name="password" autoComplete="current-password" type="password" />
              </label>
            )}
            {waiting && (
              <p role="status" className="text-small text-secondary">
                {words.wait}
              </p>
            )}
            {error && (
              <p role="alert" className="text-small text-danger">
                {error}
              </p>
            )}
            <DialogFooter>
              <Button
                type="button"
                variant="outline"
                disabled={busy && !waiting}
                onClick={() => {
                  authorization.current?.abort()
                  setEditing(null)
                }}
              >
                {words.cancel}
              </Button>
              <Button type="submit" disabled={busy}>
                {editing === 'profile' ? words.save : bound ? words.unlink : words.link}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </div>
  )
}
