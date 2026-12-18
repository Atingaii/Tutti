import { useEffect, useState, useRef } from 'react'
import { publicRelayIPv4 } from '@shared/remote/workspace'
import { Button } from '@renderer/components/ui/button'
import { Input } from '@renderer/components/ui/input'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { Badge } from '@renderer/components/ui/badge'
import { WorkspaceError } from './api'
import { copy, manage } from './management'
import { formatTimeOnly } from './admin-model'

const c = copy.relayPanel
interface NodeRow {
  id: string
  name: string
  label: string
  domain: string
  enabled: number
  active?: number | null
  penaltyMs?: number
  bulk?: number
  draining?: number
  priority: number
  online: boolean
  activated?: number
  claimed: number
  expires: number
  seen?: number
  load?: number | null
  connections?: number | null
  bytes?: number | null
  memory?: number | null
  version?: string
}
interface Inventory {
  primaryActive?: number | null
  nodes: NodeRow[]
  now: number
}
interface Ticket {
  id: string
  token: string
  expiresAt: number
}
function command({ token }: Ticket) {
  if (!/^[\w-]{43}$/.test(token) || !/^https:\/\/[a-z0-9.-]+$/.test(location.origin))
    throw new Error('Invalid relay installer')
  return `curl -fsSL ${location.origin}/workspace/relay.sh | bash -s -- ${token}`
}
function size(bytes?: number | null) {
  if (bytes == null) return '—'
  return bytes >= 2 ** 30
    ? (bytes / 2 ** 30).toFixed(2) + ' GiB'
    : (bytes / 2 ** 20).toFixed(1) + ' MiB'
}

export function AdminRelays({ sid, revision }: { sid: string; revision: number }) {
  const [data, setData] = useState<Inventory>()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [ticket, setTicket] = useState<{ id: string; text: string; expiresAt: number }>()
  const [copied, setCopied] = useState(false)
  const [editing, setEditing] = useState(false)
  const [removing, setRemoving] = useState('')
  const [name, setName] = useState('')
  const [label, setLabel] = useState('')
  const [mode, setMode] = useState('auto')
  const validAddress =
    mode === 'auto' ||
    (mode === 'ip' ? publicRelayIPv4(label) : /^[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?$/.test(label))
  const [refresh, setRefresh] = useState(0)
  const [primary, setPrimary] = useState<{ ms: number; version?: string }>()
  const request = useRef(0)
  useEffect(() => {
    const controller = new AbortController()
    let pending = false
    const read = async () => {
      if (pending || document.hidden) return
      pending = true
      const current = ++request.current
      const started = performance.now()
      void fetch('/workspace/relay/v1', {
        credentials: 'omit',
        cache: 'no-store',
        redirect: 'error',
        signal: AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]),
      })
        .then(async (res) => {
          const info = await res.json()
          if (!res.ok || info.protocol !== 1) throw new Error()
          if (!controller.signal.aborted)
            setPrimary({ ms: Math.round(performance.now() - started), version: info.version })
        })
        .catch(() => {
          if (!controller.signal.aborted) setPrimary({ ms: -1 })
        })
      try {
        const result = await manage<Inventory>(sid, { action: 'relayList' })
        if (!controller.signal.aborted && current === request.current) {
          setData(result)
          setTicket((prev) =>
            prev &&
            prev.expiresAt > result.now &&
            result.nodes.some((n) => n.id === prev.id && !n.claimed)
              ? prev
              : undefined,
          )
        }
      } catch {
        if (!controller.signal.aborted && current === request.current) setError(c.failure)
      } finally {
        pending = false
      }
    }
    void read()
    const timer = window.setInterval(read, 25000)
    document.addEventListener('visibilitychange', read)
    return () => {
      controller.abort()
      clearInterval(timer)
      document.removeEventListener('visibilitychange', read)
    }
  }, [sid, revision, refresh])
  async function change(body: object, create = false) {
    if (busy) return
    setBusy(true)
    setError('')
    request.current++
    try {
      const next = await manage<Ticket>(sid, body)
      if (create) {
        setTicket({ ...next, text: command(next) })
        setCopied(false)
        setEditing(false)
        setName('')
        setLabel('')
        setMode('auto')
      }
      setRemoving('')
      setRefresh((n) => n + 1)
    } catch (err) {
      setError(
        err instanceof WorkspaceError && err.code === 'duplicate_node' ? c.duplicate : c.failure,
      )
    } finally {
      setBusy(false)
    }
  }
  const nodes = data?.nodes ?? []
  const suggestedName = Array.from({ length: 8 }, (_, i) => c.defaultName + ' ' + (i + 1)).find(
    (name) => !nodes.some((n) => n.name === name),
  )!
  return (
    <div className="flex min-w-0 flex-col gap-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="text-row font-semibold">
          {c.regions}{' '}
          <span className="ml-1 text-small font-normal text-secondary">
            {nodes.filter((n) => n.online && n.enabled).length} / {nodes.length} {c.online}
          </span>
        </div>
        <Button
          size="sm"
          disabled={busy || nodes.length >= 7 || !!ticket}
          onClick={() => setEditing((v) => !v)}
        >
          {editing ? c.cancel : c.add}
        </Button>
      </div>
      {error && (
        <div role="alert" className="text-small text-destructive">
          {error}
        </div>
      )}
      {editing && (
        <form
          className="console-card space-y-3 p-4"
          onSubmit={(event) => {
            event.preventDefault()
            if (!validAddress) return
            void change(
              {
                action: 'relayCreate',
                name: name.trim() || suggestedName,
                ...(mode === 'domain'
                  ? { label }
                  : { mode: 'ip', address: mode === 'auto' ? '' : label }),
                priority: 50,
              },
              true,
            )
          }}
        >
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="min-w-0 space-y-1 text-small">
              {c.name}
              <Input
                value={name}
                placeholder={suggestedName}
                maxLength={48}
                onChange={(e) => setName(e.target.value)}
              />
            </label>
            <label className="min-w-0 space-y-1 text-small">
              {c.mode}
              <select
                className="block w-full rounded-lg border border-border bg-card px-2 py-1.5 text-ui"
                value={mode}
                disabled={busy}
                onChange={(e) => {
                  setMode(e.target.value)
                  setLabel('')
                }}
              >
                <option value="auto">{c.automatic}</option>
                <option value="ip">{c.manual}</option>
                <option value="domain">{c.named}</option>
              </select>
            </label>
          </div>
          {mode !== 'auto' && (
            <label className="block min-w-0 space-y-1 text-small">
              {mode === 'domain' ? c.domain : c.manual}
              <span className="flex items-center gap-1">
                <Input
                  required
                  disabled={busy}
                  maxLength={mode === 'domain' ? 47 : 15}
                  value={label}
                  placeholder={mode === 'domain' ? 'east' : '203.0.113.10'}
                  aria-invalid={!!label && !validAddress}
                  onChange={(e) => setLabel(e.target.value.trim().toLowerCase())}
                />
                {mode === 'domain' && (
                  <span className="shrink-0 text-secondary">.relay.sparkon.cn</span>
                )}
              </span>
              {label && !validAddress && (
                <span role="alert" className="text-destructive">
                  {mode === 'ip' ? c.invalidIP : c.invalidDomain}
                </span>
              )}
            </label>
          )}
          <p className="text-small text-secondary">{mode === 'domain' ? c.dns : c.ipHelp}</p>
          <p className="text-small text-secondary">{c.agreement}</p>
          <Button size="sm" type="submit" disabled={busy || !validAddress}>
            {c.generate}
          </Button>
        </form>
      )}
      {ticket && (
        <div className="console-card space-y-3 p-4">
          <p className="text-small">
            {c.once} {formatTimeOnly(ticket.expiresAt)}
          </p>
          <textarea
            rows={3}
            wrap="soft"
            spellCheck={false}
            className="block w-full resize-none rounded-lg bg-subtle p-2 font-mono text-small break-all [field-sizing:content]"
            aria-label={c.generate}
            readOnly
            value={ticket.text}
            onFocus={(ev) => ev.currentTarget.select()}
          />
          <div className="flex gap-2">
            <Button
              size="sm"
              onClick={() =>
                void navigator.clipboard
                  .writeText(ticket.text)
                  .then(() => setCopied(true))
                  .catch(() => setError(copy.copyFailed))
              }
            >
              {copied ? c.copied : c.copy}
            </Button>
            <Button size="sm" variant="outline" onClick={() => setTicket(undefined)}>
              {c.hide}
            </Button>
          </div>
        </div>
      )}
      <div className="console-list">
        <div className="flex flex-wrap items-center justify-between gap-2 p-4">
          <div>
            <div className="font-medium">
              {c.primary} <Badge variant="secondary">{c.default}</Badge>
            </div>
            <div className="mt-1 text-small text-secondary">
              {location.hostname} · {c.active} {data?.primaryActive ?? '—'}{' '}
              {primary?.version && '· ' + primary.version}
            </div>
          </div>
          <span className="text-small text-secondary">
            {primary
              ? primary.ms < 0
                ? c.unreachable
                : c.online + ' · ' + primary.ms + ' ms'
              : '…'}
          </span>
        </div>
        {!data && !error && <Skeleton className="m-3 h-16" />}
        {data && !nodes.length && <p className="p-4 text-small text-secondary">{c.empty}</p>}
        {nodes.map((n) => {
          const state =
            n.draining && n.enabled
              ? c.draining
              : !n.enabled
                ? c.disabled
                : !n.claimed
                  ? n.expires > data!.now
                    ? c.pending
                    : c.expired
                  : n.online
                    ? c.online
                    : !n.activated && publicRelayIPv4(n.domain)
                      ? c.certPending
                      : n.seen
                        ? c.offline
                        : c.starting
          const update = (enabled: boolean, priority: number) =>
            change({ action: 'relayUpdate', id: n.id, enabled, priority })
          return (
            <section key={n.id} className="space-y-3 p-4">
              <div className="flex flex-wrap items-start justify-between gap-2">
                <div className="min-w-0">
                  <div className="flex flex-wrap items-center gap-2 font-medium">
                    <span className="wrap-anywhere">{n.name}</span>
                    <span
                      className={
                        n.online && n.enabled
                          ? 'text-small text-success'
                          : 'text-small text-secondary'
                      }
                    >
                      {state}
                    </span>
                  </div>
                  <div className="mt-1 text-small text-secondary wrap-anywhere">
                    {n.domain === 'auto' ? c.awaitAddress : n.domain}{' '}
                    {n.version && '· ' + n.version}
                  </div>
                </div>
                <div className="flex flex-wrap items-center gap-1">
                  {n.claimed === 1 && (
                    <>
                      {(['bulk', 'draining'] as const).map((key) => (
                        <Button
                          key={key}
                          size="sm"
                          variant={n[key] ? 'secondary' : 'outline'}
                          aria-pressed={!!n[key]}
                          disabled={busy}
                          onClick={() =>
                            void change({
                              action: 'relayUpdate',
                              id: n.id,
                              enabled: !!n.enabled,
                              priority: n.priority,
                              [key]: !n[key],
                            })
                          }
                        >
                          {n[key] ? '✓ ' : ''}
                          {c[key]}
                        </Button>
                      ))}
                      <select
                        className="console-select"
                        aria-label={c.priority}
                        value={n.priority}
                        disabled={busy}
                        onChange={(e) => void update(!!n.enabled, Number(e.target.value))}
                      >
                        <option value={10}>{c.high}</option>
                        <option value={50}>{c.normal}</option>
                        <option value={90}>{c.low}</option>
                      </select>
                      <Button
                        size="sm"
                        variant="outline"
                        disabled={busy}
                        onClick={() => void update(!n.enabled, n.priority)}
                      >
                        {n.enabled ? c.disable : c.enable}
                      </Button>
                    </>
                  )}
                  <Button
                    size="sm"
                    variant="ghost"
                    disabled={busy}
                    onClick={() => setRemoving(n.id)}
                  >
                    {c.remove}
                  </Button>
                </div>
              </div>
              {n.seen && (
                <div className="grid grid-cols-2 gap-x-3 gap-y-2 rounded-lg bg-subtle p-3 text-small sm:grid-cols-4">
                  {[
                    [c.active, n.active ?? '—'],
                    [c.penalty, (n.penaltyMs ?? 0) + ' ms'],
                    [c.connections, n.connections ?? '—'],
                    [c.traffic, size(n.bytes)],
                    [c.load, n.load ?? '—'],
                    [c.memory, size(n.memory)],
                    [c.last, formatTimeOnly(n.seen)],
                  ].map(([k, v]) => (
                    <div key={k}>
                      <div className="text-secondary">{k}</div>
                      <div className="mt-1 font-medium tabular-nums">{v}</div>
                    </div>
                  ))}
                </div>
              )}
              {removing === n.id && (
                <div className="flex flex-wrap items-center gap-2 text-small">
                  <span className="min-w-40 flex-1">{c.confirm}</span>
                  <Button size="sm" variant="outline" onClick={() => setRemoving('')}>
                    {c.cancel}
                  </Button>
                  <Button
                    size="sm"
                    disabled={busy}
                    variant="destructive"
                    onClick={() => void change({ action: 'relayDelete', id: n.id })}
                  >
                    {c.remove}
                  </Button>
                </div>
              )}
            </section>
          )
        })}
      </div>
      <p className="text-small text-secondary">{c.help}</p>
    </div>
  )
}
